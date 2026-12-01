#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $root = Split-Path $PSScriptRoot -Parent
    foreach ($file in 'Core\Auth.ps1', 'Core\Logging.ps1', 'AD\Actions.ps1', 'AD\Bulk.ps1', 'Reports\Reports.ps1', 'Integrations\M365.ps1', 'AD\Offboarding.ps1') {
        . (Join-Path $root "src\$file")
    }
    foreach ($name in 'Get-ADUser', 'Get-ADObject', 'Get-ADOptionalFeature', 'Restore-ADObject', 'Unlock-ADAccount', 'Set-ADAccountPassword',
        'Get-ADPrincipalGroupMembership', 'Get-ConnectionInformation', 'Connect-ExchangeOnline', 'Get-ITCoreExoMailbox',
        'Set-ITCoreExoMailbox', 'Set-ITCoreExoMailboxAutoReplyConfiguration') {
        Set-Item -Path "function:global:$name" -Value {
            [CmdletBinding()]
            param([Parameter(ValueFromPipeline)]$Identity, $Filter, $SearchBase, $SearchScope, $Properties, $Credential,
                $Server, $ResultSetSize, [switch]$IncludeDeletedObjects, $TargetPath, $Confirm, $NewPassword, [switch]$Reset,
                $UserPrincipalName, $Prefix, $ShowBanner, $CommandName, $Type, $AutoReplyState, $InternalMessage, $ExternalAudience)
        }
    }
    $script:AccountGuid = [guid]'936309ed-7235-4eaa-84bb-c44c5437487f'
    $script:TenantGuid = [guid]'59cfbc8d-f2af-415d-8ab6-01e9c4d25fcc'
    $script:Office = 'OU=Helpdesk,DC=example,DC=test'

    function Reset-AdministrationState {
        $Global:ITCoreDemo = $false
        $Global:ITCoreDryRun = $false
        $Global:ITCoreRole = 'admin'
        $Global:Use_Creds_Status = $false
        $Global:Creds = $null
        $Global:Config = [pscustomobject]@{
            domain = [pscustomobject]@{ dnsName = 'example.test'; baseDn = 'DC=example,DC=test' }
            access = [pscustomobject]@{ recycleBinEnabled = $true; adminGroup = 'Admins'; protectedGroups = @('Protected')
                delegated = [pscustomobject]@{ group = 'Helpdesk'; rules = @([pscustomobject]@{ ou = $script:Office; actions = @('UnlockUser') }) }
            }
            integrations = [pscustomobject]@{ office365 = [pscustomobject]@{ enabled = $true; offboardingMailbox = [pscustomobject]@{
                enabled = $true; tenantId = [string]$script:TenantGuid; operatorUpn = 'operator@example.test'; internalReply = '<Support>'
            } } }
        }
    }
}

Describe 'Delegated support' {
    BeforeEach {
        Reset-AdministrationState
        Mock Write-ITCoreLog {}
        $Global:ITCoreRole = 'delegated'
        $Global:Admin_User_Name = 'helpdesk.user'
        $Global:Use_Creds_Status = $true
        $Global:Creds = [pscredential]::new('helpdesk.user', (ConvertTo-SecureString 'fixture-only' -AsPlainText -Force))
        Mock Get-ITCoreGroupSids { if ($Group -eq 'Helpdesk') { 'S-1' } }
        Mock Get-ADUser {
            if ($Identity -eq 'helpdesk.user') { return [pscustomobject]@{ SID = @{ Value = 'S-1' } } }
            [pscustomobject]@{ SID = @{ Value = 'S-2' }; ObjectGUID = $script:AccountGuid }
        }
        Mock Unlock-ADAccount {}
        Mock Set-ADAccountPassword {}
    }

    It 'grants the delegated role only when no higher priority group applies' {
        Get-ITCoreRole -UserSid 'S-1' -DelegatedSids 'S-1' | Should -Be 'delegated'
        Get-ITCoreRole -UserSid 'S-1' -ReadOnlySids 'S-1' -DelegatedSids 'S-1' | Should -Be 'readonly'
        Get-ITCoreRole -UserSid 'S-1' -AdminSids 'S-1' -DelegatedSids 'S-1' | Should -Be 'admin'
    }

    It 'checks the configured OU and applies a permitted unlock using the verified GUID' {
        Unlock-ITCoreAccount -Identity 'target.user' -UserAccount
        Should -Invoke Get-ADUser -Times 1 -Exactly -ParameterFilter { $SearchBase -eq $script:Office -and $SearchScope -eq 'Subtree' -and $Credential.UserName -eq 'helpdesk.user' }
        Should -Invoke Unlock-ADAccount -Times 1 -Exactly -ParameterFilter { $Identity -eq $script:AccountGuid -and $Credential.UserName -eq 'helpdesk.user' }
    }

    It 'rejects a user outside the OU and denies actions outside the allowlist' {
        Mock Get-ADUser {} -ParameterFilter { $SearchBase -eq $script:Office }
        { Unlock-ITCoreAccount -Identity 'target.user' -UserAccount } | Should -Throw '*outside*'
        { Unlock-ITCoreAccount -Identity 'demo-pc' } | Should -Throw '*not allowed*'
        $password = ConvertTo-SecureString 'fixture-only' -AsPlainText -Force
        { Set-ITCorePassword -User 'target.user' -NewPassword $password } | Should -Throw '*outside*'
        Should -Invoke Unlock-ADAccount -Times 0 -Exactly
        Should -Invoke Set-ADAccountPassword -Times 0 -Exactly
    }

    It 'resets a password only when that action is separately granted' {
        $Global:Config.access.delegated.rules[0].actions = @('ResetPassword')
        $password = ConvertTo-SecureString 'fixture-only' -AsPlainText -Force
        Set-ITCorePassword -User 'target.user' -NewPassword $password
        Should -Invoke Get-ADUser -Times 1 -Exactly -ParameterFilter { $Identity -eq $script:AccountGuid -and $Credential.UserName -eq 'helpdesk.user' }
        Should -Invoke Set-ADAccountPassword -Times 1 -Exactly -ParameterFilter { $Reset -and $Credential.UserName -eq 'helpdesk.user' }
    }

    It 'denies protected targets and revoked delegation before writing' {
        Mock Get-ITCoreGroupSids { 'S-2' } -ParameterFilter { $Group -eq 'Admins' }
        { Unlock-ITCoreAccount -Identity 'target.user' -UserAccount } | Should -Throw '*protected*'
        Mock Get-ITCoreGroupSids {} -ParameterFilter { $Group -eq 'Helpdesk' }
        { Unlock-ITCoreAccount -Identity 'target.user' -UserAccount } | Should -Throw '*no longer*'
        Should -Invoke Unlock-ADAccount -Times 0 -Exactly
    }
}

Describe 'Recycle Bin' {
    BeforeEach {
        Reset-AdministrationState
        Mock Write-ITCoreLog {}
        Mock Get-ADOptionalFeature { [pscustomobject]@{ EnabledScopes = @('Configuration') } }
        Mock Get-ADObject { [pscustomobject]@{ ObjectClass = 'organizationalUnit' } } -ParameterFilter { $Identity -eq $script:Office }
        Mock Get-ADObject { [pscustomobject]@{ ObjectClass = 'user'; Deleted = $true; lastKnownParent = $script:Office; 'msDS-LastKnownRDN' = 'Former User' } } -ParameterFilter { $Identity -eq $script:AccountGuid }
        Mock Restore-ADObject {}
    }

    It 'validates the original location and restores by GUID on the configured server' {
        Restore-ITCoreDeletedAccount -ObjectGuid $script:AccountGuid -OriginalParent $script:Office -Confirm:$false
        Should -Invoke Restore-ADObject -Times 1 -Exactly -ParameterFilter { $Identity -eq $script:AccountGuid -and $TargetPath -eq $script:Office -and $Server -eq 'example.test' }
    }

    It 'honors simulation and rejects moved targets and operators without the admin role' {
        $Global:ITCoreDryRun = $true
        Restore-ITCoreDeletedAccount -ObjectGuid $script:AccountGuid -OriginalParent $script:Office -Confirm:$false
        { Restore-ITCoreDeletedAccount -ObjectGuid $script:AccountGuid -OriginalParent 'OU=Other,DC=example,DC=test' -Confirm:$false } | Should -Throw '*changed*'
        $Global:ITCoreRole = 'delegated'
        { Restore-ITCoreDeletedAccount -ObjectGuid $script:AccountGuid -OriginalParent $script:Office -Confirm:$false } | Should -Throw '*administrators*'
        Should -Invoke Restore-ADObject -Times 0 -Exactly
    }
}

Describe 'Exchange Online mailbox preservation' {
    BeforeEach {
        Reset-AdministrationState
        Mock Write-ITCoreLog {}
        Mock Import-Module {} -ParameterFilter { $Name -eq 'ExchangeOnlineManagement' }
        Mock Get-ConnectionInformation { [pscustomobject]@{ TenantID = $script:TenantGuid; UserPrincipalName = 'operator@example.test'; ModulePrefix = 'ITCoreExo'; TokenStatus = 'Active' } }
        Mock Connect-ExchangeOnline {}
        Mock Get-ITCoreExoMailbox { [pscustomobject]@{ UserPrincipalName = 'leaver@example.test'; IsDirSynced = $false; ExchangeGuid = $script:AccountGuid; RecipientTypeDetails = 'UserMailbox' } }
        Mock Set-ITCoreExoMailbox {}
        Mock Set-ITCoreExoMailboxAutoReplyConfiguration {}
        Mock Initialize-ITCoreAdminCredential {}
        Mock Get-ADPrincipalGroupMembership {}
        Mock Remove-ITCoreM365AllLicenses {}
    }

    It 'converts the verified mailbox and sends only an internal plain-text reply' {
        Set-ITCoreOffboardingMailbox -Upn 'leaver@example.test' -Confirm:$false
        Should -Invoke Set-ITCoreExoMailbox -Times 1 -Exactly -ParameterFilter { $Identity -eq $script:AccountGuid -and $Type -eq 'Shared' }
        Should -Invoke Set-ITCoreExoMailboxAutoReplyConfiguration -Times 1 -Exactly -ParameterFilter { $ExternalAudience -eq 'None' -and $InternalMessage -eq '&lt;Support&gt;' }
    }

    It 'rejects a different tenant, and never connects during simulation' {
        Mock Get-ConnectionInformation { [pscustomobject]@{ TenantID = [guid]::NewGuid() } }
        { Set-ITCoreOffboardingMailbox -Upn 'leaver@example.test' -Confirm:$false } | Should -Throw '*does not match*'
        $Global:ITCoreDryRun = $true
        Set-ITCoreOffboardingMailbox -Upn 'leaver@example.test' -Confirm:$false
        Should -Invoke Get-ConnectionInformation -Times 1 -Exactly
        Should -Invoke Connect-ExchangeOnline -Times 0 -Exactly
        Should -Invoke Set-ITCoreExoMailbox -Times 0 -Exactly
    }

    It 'retains licenses even when mailbox preservation fails' {
        Mock Set-ITCoreOffboardingMailbox { throw 'Exchange unavailable' }
        $result = @(Invoke-ITCoreOffboarding -User @{ Sam = 'leaver'; Upn = 'leaver@example.test' } -Steps 'office365', 'mailbox')
        ($result.Status -join ',') | Should -Be 'Skipped,Error'
        Should -Invoke Remove-ITCoreM365AllLicenses -Times 0 -Exactly
    }
}
