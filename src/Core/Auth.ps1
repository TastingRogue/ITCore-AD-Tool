# ITCore - roles inside the tool.
# This is a convenience guard. Real security is the permissions of the stored AD account:
# give read-only operators an AD account that cannot write, and the directory enforces it too.

function Get-ITCoreGroupSids {
    # SIDs (string) of all members of a group, including nested groups. Empty list if no group is configured.
    param([string]$Group, [pscredential]$Credential)
    if ([string]::IsNullOrWhiteSpace($Group)) { return @() }
    $auth = @{}
    if ($Credential) { $auth.Credential = $Credential }
    return @(Get-ADGroupMember -Identity $Group -Recursive -ErrorAction Stop @auth | ForEach-Object { $_.SID.Value })
}

function Get-ITCoreRole {
    # Returns 'admin', 'readonly' or 'none'. Admin wins when the user is in both groups.
    param(
        [Parameter(Mandatory)][string]$UserSid,
        [string[]]$AdminSids = @(),
        [string[]]$ReadOnlySids = @(),
        [string[]]$DelegatedSids = @()
    )
    if ($AdminSids -contains $UserSid) { return 'admin' }
    if ($ReadOnlySids -contains $UserSid) { return 'readonly' }
    if ($DelegatedSids -contains $UserSid) { return 'delegated' }
    return 'none'
}

function Get-ITCoreRoleFilePath {
    param([Parameter(Mandatory)][string]$UserName)
    if ($UserName -notmatch '^[A-Za-z0-9._@\-]+$') { throw "Invalid user name for role file." }
    return (Join-Path (Join-Path $Global:ITCoreRoot 'infos') "$UserName.role")
}

function Save-ITCoreRole {
    param([Parameter(Mandatory)][string]$UserName, [Parameter(Mandatory)][ValidateSet('admin', 'readonly', 'delegated')][string]$Role)
    $path = Get-ITCoreRoleFilePath -UserName $UserName
    $dir = Split-Path $path -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Set-Content -LiteralPath $path -Value $Role -Encoding Ascii
}

function Read-ITCoreRole {
    # Fails closed: a stored credential without a role file is treated as read-only.
    param([Parameter(Mandatory)][string]$UserName)
    $path = Get-ITCoreRoleFilePath -UserName $UserName
    if (-not (Test-Path -LiteralPath $path)) { return 'readonly' }
    $value = (Get-Content -LiteralPath $path -Raw).Trim()
    if ($value -in 'admin', 'delegated') { return $value }
    return 'readonly'
}

function Assert-ITCoreCanWrite {
    param([string]$Action = 'This action', [switch]$DelegatedUserAction)
    if ($Global:ITCoreRole -eq 'readonly') {
        throw "$Action is not allowed: your role in ITCore is read-only."
    }
    if ($Global:ITCoreRole -eq 'delegated' -and -not $DelegatedUserAction) {
        throw "$Action is not allowed for delegated support."
    }
}

function Get-ITCoreDelegatedUserTarget {
    param([Parameter(Mandatory)][string]$Identity, [ValidateSet('UnlockUser', 'ResetPassword')][string]$Action)

    $policy = $Global:Config.access.delegated
    if (-not $policy.group -or -not $Global:Use_Creds_Status -or -not $Global:Creds) {
        throw 'Delegated support requires an authenticated directory account and a configured group.'
    }
    $credential = $Global:Creds
    $operator = Get-ADUser -Identity $Global:Admin_User_Name -Credential $credential -ErrorAction Stop
    if (-not $operator.SID.Value -or $operator.SID.Value -notin @(Get-ITCoreGroupSids -Group $policy.group -Credential $credential)) {
        throw 'The signed-in account is no longer in the delegated support group.'
    }
    $user = Get-ADUser -Identity $Identity -Properties adminCount -Credential $credential -ErrorAction Stop
    $guid = [guid]$user.ObjectGUID
    if ($guid -eq [guid]::Empty -or -not $user.SID.Value) { throw 'The directory did not return a unique user identity.' }
    if ($user.adminCount -eq 1) { throw 'Delegated support cannot change a protected account.' }
    $protectedGroups = @(@($Global:Config.access.adminGroup) + @($Global:Config.access.protectedGroups) | Where-Object { $_ } | Sort-Object -Unique)
    foreach ($group in $protectedGroups) {
        if ($user.SID.Value -in @(Get-ITCoreGroupSids -Group $group -Credential $credential)) {
            throw 'Delegated support cannot change a protected account.'
        }
    }
    foreach ($rule in @($policy.rules | Where-Object { $_.actions -contains $Action })) {
        if (Get-ADUser -Filter { ObjectGUID -eq $guid } -SearchBase $rule.ou -SearchScope Subtree -Credential $credential -ErrorAction Stop) { return $guid }
    }
    throw "$Action is outside the organizational units granted to delegated support."
}
