# Fake Active Directory cmdlets for smoke scenarios (appended after ITCore.ps1).
$script:FakeUsers = @()      # objects with SamAccountName, UserPrincipalName, DisplayName, DistinguishedName ...
$script:FakeCalls = @()
function Get-ADUser { param($Filter, $SearchBase, $Properties, $Identity, $Credential)
    $script:FakeCalls += "Get-ADUser"
    @($script:FakeUsers) }
function Get-ADGroupMember {}
function Get-ADComputer {}
function Get-ADPrincipalGroupMembership { @() }
function New-ADUser { param($Name, $GivenName, $Surname, $SamAccountName, $UserPrincipalName, $Path, $AccountPassword, $Enabled, $ChangePasswordAtLogon, $Credential) $script:FakeCalls += "New-ADUser:$SamAccountName" }
function Set-ADUser { param($Identity, $Replace, $Clear, $Credential) $script:FakeCalls += "Set-ADUser:$Identity" }
function Add-ADGroupMember { param($Identity, $Members, $Confirm, $Credential) $script:FakeCalls += "Add-ADGroupMember:$Identity" }
function Unlock-ADAccount { param($Identity, $Credential) $script:FakeCalls += "Unlock:$Identity" }
