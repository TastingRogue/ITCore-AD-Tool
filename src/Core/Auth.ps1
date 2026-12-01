# ITCore - roles inside the tool.
# This is a convenience guard. Real security is the permissions of the stored AD account:
# give read-only operators an AD account that cannot write, and the directory enforces it too.

function Get-ITCoreGroupSids {
    # SIDs (string) of all members of a group, including nested groups. Empty list if no group is configured.
    param([string]$Group)
    if ([string]::IsNullOrWhiteSpace($Group)) { return @() }
    return @(Get-ADGroupMember -Identity $Group -Recursive | ForEach-Object { $_.SID.Value })
}

function Get-ITCoreRole {
    # Returns 'admin', 'readonly' or 'none'. Admin wins when the user is in both groups.
    param(
        [Parameter(Mandatory)][string]$UserSid,
        [string[]]$AdminSids = @(),
        [string[]]$ReadOnlySids = @()
    )
    if ($AdminSids -contains $UserSid) { return 'admin' }
    if ($ReadOnlySids -contains $UserSid) { return 'readonly' }
    return 'none'
}

function Get-ITCoreRoleFilePath {
    param([Parameter(Mandatory)][string]$UserName)
    if ($UserName -notmatch '^[A-Za-z0-9._@\-]+$') { throw "Invalid user name for role file." }
    return (Join-Path (Join-Path $Global:ITCoreRoot 'infos') "$UserName.role")
}

function Save-ITCoreRole {
    param([Parameter(Mandatory)][string]$UserName, [Parameter(Mandatory)][ValidateSet('admin', 'readonly')][string]$Role)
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
    if ($value -eq 'admin') { return 'admin' }
    return 'readonly'
}

function Assert-ITCoreCanWrite {
    param([string]$Action = 'This action')
    if ($Global:ITCoreRole -eq 'readonly') {
        throw "$Action is not allowed: your role in ITCore is read-only."
    }
}
