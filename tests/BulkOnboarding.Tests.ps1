#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $root = Split-Path $PSScriptRoot -Parent
    foreach ($file in 'Core\Auth.ps1', 'Core\Logging.ps1', 'AD\Actions.ps1', 'AD\Naming.ps1', 'AD\Onboarding.ps1', 'AD\Bulk.ps1') {
        . (Join-Path $root "src\$file")
    }
    foreach ($name in 'Get-ADObject', 'Get-ADGroup', 'Get-ADUser', 'New-ADUser', 'Set-ADUser', 'Add-ADGroupMember') {
        Set-Item -Path "function:global:$name" -Value {
            [CmdletBinding()]
            param($Identity, $Filter, $SearchBase, $SearchScope, $ResultSetSize, $Properties, $Name,
                $GivenName, $Surname, $SamAccountName, $UserPrincipalName, $Path, $AccountPassword,
                $Enabled, $ChangePasswordAtLogon, $Replace, $Members, $Confirm, $Credential)
        }
    }
    $script:OnboardingConfigPath = Join-Path $root 'config\itcore.config.example.json'
}

Describe 'Bulk onboarding CSV' {
    BeforeEach {
        $Global:Config = Get-Content $script:OnboardingConfigPath -Raw | ConvertFrom-Json
        $Global:Config.onboarding.enabled = $true
        $Global:ITCoreDryRun = $false
        $Global:ITCoreRole = 'admin'
        $Global:Use_Creds_Status = $false
        Mock Initialize-ITCoreAdminCredential {}
        Mock Write-ITCoreLog {}
        Mock Get-ADObject {}
        Mock Get-ADGroup { [pscustomobject]@{ DistinguishedName = $Identity } }
        Mock Get-ADUser {}
        Mock New-ADUser {}
        Mock Set-ADUser {}
        Mock Add-ADGroupMember {}

        $country = $Global:Config.onboarding.countries[0]
        $company = $Global:Config.onboarding.companies[0]
        $department = $Global:Config.onboarding.departments[0]
        $script:validCsvRow = "$($country.code),$($company.name),$($department.code),$($department.titles[0])"
        $script:csv = Join-Path $TestDrive 'new-users.csv'
        @('FullName,Country,Company,Department,Title', "Ana Torres,$script:validCsvRow") | Set-Content -LiteralPath $script:csv -Encoding UTF8
    }

    It 'validates each row and previews the identity and directory target without writing' {
        Add-Content -LiteralPath $script:csv -Value @("Ana Torres,$script:validCsvRow", 'Invalid User,XX,Unknown,XX,Unknown') -Encoding UTF8
        $plan = @(Import-ITCoreBulkCsv -Path $script:csv)
        ($plan.Status -join ',') | Should -Be 'Ready,Invalid,Invalid'
        $plan[0].Action | Should -Be 'CreateUser'
        $plan[0].Identity | Should -Be 'ana.torres'
        $plan[0].Mail | Should -Be 'ana.torres@contoso.com'
        $plan[0].OU | Should -Be $Global:Config.ou.employees
        $plan[0].Group | Should -BeLike 'CN=US-Employees,*'
        $plan[0].Spec.Password | Should -BeNullOrEmpty
        Should -Invoke New-ADUser -Times 0 -Exactly
    }

    It 'skips invalid rows and creates approved accounts disabled without retaining passwords' {
        Add-Content -LiteralPath $script:csv -Value 'Invalid User,XX,Unknown,XX,Unknown' -Encoding UTF8
        $plan = @(Import-ITCoreBulkCsv -Path $script:csv)
        $result = @(Invoke-ITCoreBulk -Plan $plan)
        ($result.Result -join ',') | Should -Be 'OK (created disabled),Skipped'
        $result[0].Spec.Password | Should -BeNullOrEmpty
        Should -Invoke New-ADUser -Times 1 -Exactly -ParameterFilter { $SamAccountName -eq 'ana.torres' -and -not $Enabled -and $ChangePasswordAtLogon -and $AccountPassword -is [securestring] }
        Should -Invoke Add-ADGroupMember -Times 1 -Exactly -ParameterFilter { $Members -eq 'ana.torres' }
    }

    It 'preserves simulation and read-only safeguards' {
        $plan = @(Import-ITCoreBulkCsv -Path $script:csv)
        $Global:ITCoreDryRun = $true
        (Invoke-ITCoreBulk -Plan $plan).Result | Should -Be 'DryRun (no change)'
        $Global:ITCoreRole = 'readonly'
        { Invoke-ITCoreBulk -Plan $plan } | Should -Throw '*read-only*'
        Should -Invoke New-ADUser -Times 0 -Exactly
    }

    It 'handles a conflict after preview without silently choosing a different account' {
        $plan = @(Import-ITCoreBulkCsv -Path $script:csv)
        Mock Get-ITCoreIdentityConflict { 'e-mail in use by someone else' }
        (Invoke-ITCoreBulk -Plan $plan).Result | Should -Be 'Error: e-mail in use by someone else'
        Should -Invoke New-ADUser -Times 0 -Exactly
    }

    It 'distinguishes a created account with a failed follow-up step from a failed creation' {
        $plan = @(Import-ITCoreBulkCsv -Path $script:csv)
        Mock Add-ADGroupMember { throw 'Group write denied' }
        (Invoke-ITCoreBulk -Plan $plan).Result | Should -BeLike 'Warning: Created disabled.*Group write denied*'
        Should -Invoke New-ADUser -Times 1 -Exactly
    }
}
