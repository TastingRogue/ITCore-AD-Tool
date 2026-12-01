#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = Join-Path $env:TEMP ("itcore-test-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path (Join-Path $Global:ITCoreRoot 'infos') -Force | Out-Null
    foreach ($f in 'Core\Logging.ps1', 'Core\Auth.ps1', 'Core\Config.ps1', 'AD\Actions.ps1', 'AD\Bulk.ps1', 'Integrations\Custom.ps1', 'Integrations\M365.ps1', 'Integrations\Slack.ps1', 'AD\Offboarding.ps1') {
        . (Join-Path $script:Root "src\$f")
    }
    Set-Item -Path 'function:global:Get-ADComputer' -Value { param($SearchBase, $Filter, $Properties, $Identity) }
    Set-Item -Path 'function:global:Get-ADPrincipalGroupMembership' -Value { param($Identity) }
    $Global:MailSuffix = '@acme.org'
}

AfterAll { Remove-Item -LiteralPath $Global:ITCoreRoot -Recurse -Force -ErrorAction SilentlyContinue }

function script:Reset-State {
    $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false
    $Global:Config = [pscustomobject]@{
        ou = [pscustomobject]@{ computers = 'OU=PC,DC=x'; employees = 'OU=E,DC=x' }
        access = [pscustomobject]@{ protectedGroups = @('Domain Admins') }
        integrations = [pscustomobject]@{
            firewalls = [pscustomobject]@{ enabled = $true; urlFormat = 'https://{0}.acme.org:4444/api'; hosts = @([pscustomobject]@{ name = 'fw-one'; secret = 'fw-one-key'; enabled = $true }, [pscustomobject]@{ name = 'fw-off'; secret = 'fw-off-key'; enabled = $false }) }
            redmine = [pscustomobject]@{ enabled = $true; baseUrl = 'https://redmine.acme.org/'; secret = 'redmine-key' }
            slack = [pscustomobject]@{ enabled = $true; mode = 'scim'; secret = 'slack-token' }
            custom = @()
        }
    }
}

Describe 'Redmine built-in definition' {
    BeforeEach { Reset-State }
    It 'is a valid definition for the REST engine' {
        $d = New-ITCoreRedmineDefinition
        Test-ITCoreCustomIntegration -Definition $d | Should -BeNullOrEmpty
        $d.baseUrl | Should -Be 'https://redmine.acme.org'
    }
}

Describe 'Computers managed by the user' {
    BeforeEach { Reset-State; Mock Disable-ITCoreComputer {} }
    It 'disables each one and returns the names' {
        Mock Get-ADComputer { @([pscustomobject]@{ Name = 'PC-1' }, [pscustomobject]@{ Name = 'PC-2' }) }
        (Disable-ITCoreUserComputers -Sam 'jane.doe') -join ',' | Should -Be 'PC-1,PC-2'
        Should -Invoke Disable-ITCoreComputer -Times 2 -Exactly
    }
    It 'returns an empty list when there are none' {
        Mock Get-ADComputer { @() }
        @(Disable-ITCoreUserComputers -Sam 'jane.doe').Count | Should -Be 0
        Should -Invoke Disable-ITCoreComputer -Times 0 -Exactly
    }
}

Describe 'Firewall hosts (Sophos UTM)' {
    BeforeEach {
        Reset-State
        Mock Get-ITCoreSecret { 'fw-key-123' }
        Mock Invoke-RestMethod -ParameterFilter { $Method -eq 'Get' } {
            @([pscustomobject]@{ _ref = 'REF_A1'; comment = 'Laptop of Jane Doe' }, [pscustomobject]@{ _ref = 'REF_B2'; comment = 'Laptop of John Smith' }, [pscustomobject]@{ _ref = 'REF_C3'; comment = 'Phone of Jane Doe' })
        }
        Mock Invoke-RestMethod -ParameterFilter { $Method -eq 'Delete' } {}
    }
    It 'deletes only the hosts that end with the user name, on enabled firewalls' {
        $r = @(Remove-ITCoreFirewallHost -Sam 'jane.doe')
        $r.Count | Should -Be 1
        $r[0].Firewall | Should -Be 'fw-one'
        $r[0].Found | Should -Be 2; $r[0].Deleted | Should -Be 2; $r[0].Error | Should -Be ''
        Should -Invoke Invoke-RestMethod -Times 2 -Exactly -ParameterFilter { $Method -eq 'Delete' }
        Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Delete' -and $Uri -eq 'https://fw-one.acme.org:4444/api/objects/network/host/REF_A1' -and $Headers.Authorization -like 'Basic *' }
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Uri -like '*REF_B2*' }
    }
    It 'refuses to follow redirects' {
        Remove-ITCoreFirewallHost -Sam 'jane.doe' | Out-Null
        Should -Invoke Invoke-RestMethod -Times 3 -Exactly -ParameterFilter { $MaximumRedirection -eq 0 }
    }
    It 'reports a missing API key without calling the firewall' {
        Mock Get-ITCoreSecret { $null }
        $r = @(Remove-ITCoreFirewallHost -Sam 'jane.doe')
        $r[0].Error | Should -Match 'No API key stored'
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly
    }
    It 'stops if a host reference has unexpected characters' {
        Mock Invoke-RestMethod -ParameterFilter { $Method -eq 'Get' } { @([pscustomobject]@{ _ref = '../../x'; comment = 'Jane Doe' }) }
        $r = @(Remove-ITCoreFirewallHost -Sam 'jane.doe')
        $r[0].Error | Should -Match 'Unexpected host reference'
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'Delete' }
    }
    It 'rejects an unsafe user name and an http firewall URL' {
        { Remove-ITCoreFirewallHost -Sam 'a*b' } | Should -Throw '*not allowed*'
        $Global:Config.integrations.firewalls.urlFormat = 'http://{0}.acme.org/api'
        @(Remove-ITCoreFirewallHost -Sam 'jane.doe')[0].Error | Should -Match 'https'
    }
    It 'sends nothing in dry-run' {
        $Global:ITCoreDryRun = $true
        Remove-ITCoreFirewallHost -Sam 'jane.doe' | Out-Null
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly
    }
}

Describe 'Invoke-ITCoreOffboarding' {
    BeforeEach {
        Reset-State
        $script:user = [pscustomobject]@{ Sam = 'jane.doe'; Upn = 'jane.doe@acme.org'; Mail = 'jane.doe@acme.org' }
        Mock Initialize-ITCoreAdminCredential {}
        Mock Test-ITCoreProtectedAccount { $false }
        Mock Disable-ITCoreEmployee {}
        Mock Disable-ITCoreUserComputers { 'PC-1' }
        Mock Remove-ITCoreFirewallHost { [pscustomobject]@{ Firewall = 'fw-one'; Found = 1; Deleted = 1; Error = '' } }
        Mock Invoke-ITCoreCustomOffboarding { 'Done' }
        Mock Remove-ITCoreM365AllLicenses { 'ENTERPRISEPACK' }
        Mock Disable-ITCoreSlackUser {}
    }

    It 'runs the chosen steps in order and reports each one' {
        $r = @(Invoke-ITCoreOffboarding -User $script:user -Steps 'ad-user', 'computers', 'firewall', 'redmine', 'office365', 'slack')
        ($r.Step -join ',') | Should -Be 'ad-user,computers,firewall,redmine,office365,slack'
        ($r.Status | Select-Object -Unique) | Should -Be 'Done'
        $r[1].Detail | Should -Be 'PC-1'
        $r[4].Detail | Should -Be 'ENTERPRISEPACK'
        Should -Invoke Disable-ITCoreEmployee -Times 1 -Exactly -ParameterFilter { $User -eq 'jane.doe' }
        Should -Invoke Disable-ITCoreSlackUser -Times 1 -Exactly -ParameterFilter { $Email -eq 'jane.doe@acme.org' }
    }

    It 'does only what was chosen' {
        Invoke-ITCoreOffboarding -User $script:user -Steps 'office365' | Out-Null
        Should -Invoke Disable-ITCoreEmployee -Times 0 -Exactly
        Should -Invoke Remove-ITCoreFirewallHost -Times 0 -Exactly
        Should -Invoke Remove-ITCoreM365AllLicenses -Times 1 -Exactly
    }

    It 'keeps going after a failing step and reports the error' {
        Mock Disable-ITCoreEmployee { throw 'Access is denied' }
        $r = @(Invoke-ITCoreOffboarding -User $script:user -Steps 'ad-user', 'office365')
        $r[0].Status | Should -Be 'Error'
        $r[0].Detail | Should -Match 'Access is denied'
        $r[1].Status | Should -Be 'Done'
    }

    It 'marks steps with nothing to do as Skipped' {
        Mock Disable-ITCoreUserComputers { @() }
        Mock Remove-ITCoreM365AllLicenses { @() }
        Mock Invoke-ITCoreCustomOffboarding { 'Skipped' }
        Mock Remove-ITCoreFirewallHost { [pscustomobject]@{ Firewall = 'fw-one'; Found = 0; Deleted = 0; Error = '' } }
        $r = @(Invoke-ITCoreOffboarding -User $script:user -Steps 'computers', 'office365', 'redmine', 'firewall')
        ($r.Status | Select-Object -Unique) | Should -Be 'Skipped'
    }

    It 'turns a firewall error into an Error step' {
        Mock Remove-ITCoreFirewallHost { [pscustomobject]@{ Firewall = 'fw-one'; Found = 0; Deleted = 0; Error = 'No API key stored' } }
        $r = @(Invoke-ITCoreOffboarding -User $script:user -Steps 'firewall')
        $r[0].Status | Should -Be 'Error'
        $r[0].Detail | Should -Match 'No API key'
    }

    It 'refuses to start for a member of a protected group, and does nothing' {
        Mock Test-ITCoreProtectedAccount { $true }
        { Invoke-ITCoreOffboarding -User $script:user -Steps 'ad-user', 'office365' } | Should -Throw '*protected group*'
        Should -Invoke Disable-ITCoreEmployee -Times 0 -Exactly
        Should -Invoke Remove-ITCoreM365AllLicenses -Times 0 -Exactly
    }

    It 'is blocked for a read-only role' {
        $Global:ITCoreRole = 'readonly'
        { Invoke-ITCoreOffboarding -User $script:user -Steps 'ad-user' } | Should -Throw '*read-only*'
    }

    It 'rejects unsafe user names' {
        $script:user.Sam = 'x; Remove-ADUser *'
        { Invoke-ITCoreOffboarding -User $script:user -Steps 'ad-user' } | Should -Throw '*not allowed*'
    }

    It 'runs custom integrations by id, and fails clearly for one that is not enabled' {
        $Global:Config.integrations.custom = @([pscustomobject]@{ id = 'okta'; label = 'Okta'; enabled = $true })
        $r = @(Invoke-ITCoreOffboarding -User $script:user -Steps 'custom:okta', 'custom:github')
        $r[0].Status | Should -Be 'Done'
        $r[1].Status | Should -Be 'Error'
        $r[1].Detail | Should -Match "'github' is not enabled"
        Should -Invoke Invoke-ITCoreCustomOffboarding -Times 1 -Exactly
    }

    It 'rejects an unknown step name' {
        $r = @(Invoke-ITCoreOffboarding -User $script:user -Steps 'format-disk')
        $r[0].Status | Should -Be 'Error'
        $r[0].Detail | Should -Match 'Unknown'
    }

    It 'reports DryRun for steps that would change something' {
        $Global:ITCoreDryRun = $true
        $r = @(Invoke-ITCoreOffboarding -User $script:user -Steps 'ad-user', 'office365')
        ($r.Status | Select-Object -Unique) | Should -Be 'DryRun'
    }

    It 'uses the Slack robot only in robot mode' {
        $Global:Config.integrations.slack.mode = 'robot'
        $Global:Config.integrations.slack | Add-Member -NotePropertyName robotPath -NotePropertyValue 'C:\r.exe' -Force
        $Global:Config.integrations.slack | Add-Member -NotePropertyName adminUser -NotePropertyValue 'it@acme.org' -Force
        Mock Get-ITCoreSecret { 'pw' }
        Mock Start-Process {}
        $Global:ITCoreDryRun = $true
        (@(Invoke-ITCoreOffboarding -User $script:user -Steps 'slack'))[0].Status | Should -Be 'DryRun'
        Should -Invoke Start-Process -Times 0 -Exactly
        $Global:ITCoreDryRun = $false
        (@(Invoke-ITCoreOffboarding -User $script:user -Steps 'slack'))[0].Status | Should -Be 'Done'
        Should -Invoke Start-Process -Times 1 -Exactly
        Should -Invoke Disable-ITCoreSlackUser -Times 0 -Exactly
    }

    It 'describes steps in words for the confirmation dialog' {
        Get-ITCoreOffboardingStepLabel 'ad-user' | Should -Match 'Disable the AD account'
        $Global:Config.integrations.custom = @([pscustomobject]@{ id = 'okta'; label = 'Okta'; enabled = $true })
        Get-ITCoreOffboardingStepLabel 'custom:okta' | Should -Be 'Run the Okta steps'
    }
}
