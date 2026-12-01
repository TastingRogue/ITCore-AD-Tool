#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = Join-Path $env:TEMP ("itcore-test-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path (Join-Path $Global:ITCoreRoot 'infos') -Force | Out-Null
    foreach ($f in 'Core\Logging.ps1', 'Core\Auth.ps1', 'AD\Actions.ps1', 'AD\Onboarding.ps1') { . (Join-Path $script:Root "src\$f") }

    Set-Item -Path 'function:global:Get-ADUser' -Value { param($Filter, $Properties, $Identity, $Credential) }
    Set-Item -Path 'function:global:New-ADUser' -Value { param($Name, $GivenName, $Surname, $SamAccountName, $UserPrincipalName, $Path, $AccountPassword, $Enabled, $ChangePasswordAtLogon, $Credential) }
    Set-Item -Path 'function:global:Set-ADUser' -Value { param($Identity, $Replace, $Credential) }
    Set-Item -Path 'function:global:Add-ADGroupMember' -Value { param($Identity, $Members, $Confirm, $Credential) }

    $Global:MailSuffix = '@acme.org'
}

AfterAll { Remove-Item -LiteralPath $Global:ITCoreRoot -Recurse -Force -ErrorAction SilentlyContinue }

Describe 'Initial password' {
    It 'has the requested length, all character classes and no look-alike characters' {
        1..50 | ForEach-Object {
            $p = (New-ITCoreInitialPassword -Length 14).Plain
            $p.Length | Should -Be 14
            $p | Should -MatchExactly '[a-z]'
            $p | Should -MatchExactly '[A-Z]'
            $p | Should -MatchExactly '[0-9]'
            $p | Should -MatchExactly '[!#$%&*+\-=?@]'
            $p | Should -Not -MatchExactly '[0OolI1]'
        }
    }
    It 'adds the optional prefix and returns a matching SecureString' {
        $r = New-ITCoreInitialPassword -Length 12 -Prefix 'Acme-'
        $r.Plain | Should -BeLike 'Acme-*'
        $r.Plain.Length | Should -Be 17
        $r.Secure | Should -BeOfType [securestring]
        [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($r.Secure)) | Should -Be $r.Plain
    }
    It 'does not repeat (500 passwords are all different)' {
        (1..500 | ForEach-Object { (New-ITCoreInitialPassword).Plain } | Select-Object -Unique).Count | Should -Be 500
    }
    It 'rejects a length that is too short' {
        { New-ITCoreInitialPassword -Length 8 } | Should -Throw
    }
    It 'draws every value of a small range without bias towards the edges' {
        $counts = @{}; 1..3000 | ForEach-Object { $counts[(Get-ITCoreRandomIndex -Max 5)]++ }
        $counts.Keys.Count | Should -Be 5
        foreach ($k in 0..4) { $counts[$k] | Should -BeGreaterThan 450 }
    }
}

Describe 'Remove-ITCoreEmptyValues' {
    It 'drops nulls and blank strings and keeps real values' {
        $r = Remove-ITCoreEmptyValues @{ a = 'x'; b = ''; c = '  '; d = $null; e = 0; f = 'y' }
        ($r.Keys | Sort-Object) -join ',' | Should -Be 'a,e,f'
    }
}

Describe 'New-ITCoreEmployee' {
    BeforeEach {
        $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false
        Mock New-ADUser {}; Mock Set-ADUser {}; Mock Add-ADGroupMember {}
        Mock Get-ADUser { [pscustomobject]@{ DistinguishedName = 'CN=Boss,OU=E,DC=x' } }
        $script:pw = ConvertTo-SecureString 'Sup3r-Secret-Pw' -AsPlainText -Force
        $script:spec = [pscustomobject]@{
            Name = 'Ana Perez'; GivenName = 'Ana'; Surname = 'Perez'; Sam = 'ana.perez'; Upn = 'ana.perez@acme.org'
            Password = $script:pw; Path = 'OU=Employees,DC=x'; GroupDn = 'CN=MX-Employees,DC=x'; ManagerName = 'Boss Person'
            Attributes = @{ title = 'Dev'; l = ''; mobile = $null; department = 'IT' }
        }
    }

    It 'creates an enabled account that must change its password at first sign-in' {
        $r = New-ITCoreEmployee -Spec $script:spec
        $r.Created | Should -BeTrue
        $r.Warnings.Count | Should -Be 0
        Should -Invoke New-ADUser -Times 1 -Exactly -ParameterFilter { $SamAccountName -eq 'ana.perez' -and $Path -eq 'OU=Employees,DC=x' -and $Enabled -eq $true -and $ChangePasswordAtLogon -eq $true -and $UserPrincipalName -eq 'ana.perez@acme.org' }
    }

    It 'sets only non-empty attributes, resolves the manager and adds the group' {
        New-ITCoreEmployee -Spec $script:spec | Out-Null
        Should -Invoke Set-ADUser -Times 1 -Exactly -ParameterFilter { $Identity -eq 'ana.perez' -and $Replace.ContainsKey('title') -and $Replace.ContainsKey('department') -and -not $Replace.ContainsKey('l') -and -not $Replace.ContainsKey('mobile') -and $Replace['manager'] -eq 'CN=Boss,OU=E,DC=x' }
        Should -Invoke Add-ADGroupMember -Times 1 -Exactly -ParameterFilter { $Identity -eq 'CN=MX-Employees,DC=x' -and $Members -eq 'ana.perez' }
    }

    It 'keeps the account and reports warnings when later steps fail' {
        Mock Set-ADUser { throw 'denied' }
        Mock Add-ADGroupMember { throw 'no such group' }
        $r = New-ITCoreEmployee -Spec $script:spec
        $r.Created | Should -BeTrue
        $r.Warnings.Count | Should -Be 2
        ($r.Warnings -join ' ') | Should -Match 'Attributes were not set'
        ($r.Warnings -join ' ') | Should -Match 'Could not add to group'
    }

    It 'does not set a manager when the name is ambiguous' {
        Mock Get-ADUser { @([pscustomobject]@{ DistinguishedName = 'a' }, [pscustomobject]@{ DistinguishedName = 'b' }) }
        $r = New-ITCoreEmployee -Spec $script:spec
        $r.Warnings -join ' ' | Should -Match 'matched 2'
        Should -Invoke Set-ADUser -Times 1 -Exactly -ParameterFilter { -not $Replace.ContainsKey('manager') }
    }

    It 'fails when the account cannot be created' {
        Mock New-ADUser { throw 'The object already exists' }
        { New-ITCoreEmployee -Spec $script:spec } | Should -Throw '*already exists*'
        Should -Invoke Set-ADUser -Times 0 -Exactly
    }

    It 'validates the spec and the account name length' {
        $script:spec.Sam = 'this.name.is.much.too.long'
        { New-ITCoreEmployee -Spec $script:spec } | Should -Throw '*not valid*'
        $script:spec.Sam = 'a;b'
        { New-ITCoreEmployee -Spec $script:spec } | Should -Throw '*not valid*'
        $script:spec.Sam = 'ana.perez'; $script:spec.Upn = ''
        { New-ITCoreEmployee -Spec $script:spec } | Should -Throw "*missing 'Upn'*"
        $script:spec.Upn = 'ana.perez@acme.org'; $script:spec.Password = 'plain text'
        { New-ITCoreEmployee -Spec $script:spec } | Should -Throw '*SecureString*'
        Should -Invoke New-ADUser -Times 0 -Exactly
    }

    It 'accepts a 20-character account name' {
        $script:spec.Sam = 'abcdefghij.klmnopqrs'
        $script:spec.Sam.Length | Should -Be 20
        (New-ITCoreEmployee -Spec $script:spec).Created | Should -BeTrue
    }

    It 'creates nothing in dry-run or -WhatIf, and is blocked for a read-only role' {
        $Global:ITCoreDryRun = $true
        (New-ITCoreEmployee -Spec $script:spec).Created | Should -BeFalse
        $Global:ITCoreDryRun = $false
        New-ITCoreEmployee -Spec $script:spec -WhatIf 6>$null | Out-Null
        Should -Invoke New-ADUser -Times 0 -Exactly
        $Global:ITCoreRole = 'readonly'
        { New-ITCoreEmployee -Spec $script:spec } | Should -Throw '*read-only*'
    }

    It 'never writes the password to the log' {
        New-ITCoreEmployee -Spec $script:spec | Out-Null
        (Get-Content (Get-ITCoreLogPath) -Raw) | Should -Not -Match 'Sup3r-Secret-Pw'
    }
}
