# ITCore - read-only lookups behind the AD Users, AD Computers and Offboarding tabs. No window code here, so it can be tested without AD.
function Find-ITCoreUser {
    <#
    .SYNOPSIS
    Searches users whose name or logon name contains -Text. Never throws.
    .OUTPUTS
    Status is Empty (nothing typed), NotFound, Found (exactly one user), Multiple, or Error (Message has the reason).
    Users holds the AD objects: one for Found, several for Multiple.
    #>
    param([string]$Text, [string]$Properties = '*')
    $q = if ($null -eq $Text) { '' } else { $Text.Trim() }
    if (-not $q) { return [pscustomobject]@{ Status = 'Empty'; Users = @(); Pattern = ''; Message = '' } }
    $pattern = "*$q*"
    try {
        $found = @(Get-ADUser -Filter { (name -like $pattern) -or (SamAccountName -like $pattern) } -Properties $Properties -ErrorAction Stop | Where-Object { $_ })
    }
    catch { return [pscustomobject]@{ Status = 'Error'; Users = @(); Pattern = $q; Message = $_.Exception.Message } }
    $status = switch ($found.Count) { 0 { 'NotFound' } 1 { 'Found' } default { 'Multiple' } }
    [pscustomobject]@{ Status = $status; Users = $found; Pattern = $q; Message = '' }
}
function Find-ITCoreComputer {
    <#
    .SYNOPSIS
    Same as Find-ITCoreUser for computer accounts (matches the name).
    #>
    param([string]$Text, [string]$Properties = '*')
    $q = if ($null -eq $Text) { '' } else { $Text.Trim() }
    if (-not $q) { return [pscustomobject]@{ Status = 'Empty'; Computers = @(); Pattern = ''; Message = '' } }
    $pattern = "*$q*"
    try {
        $found = @(Get-ADComputer -Filter { name -like $pattern } -Properties $Properties -ErrorAction Stop | Where-Object { $_ })
    }
    catch { return [pscustomobject]@{ Status = 'Error'; Computers = @(); Pattern = $q; Message = $_.Exception.Message } }
    $status = switch ($found.Count) { 0 { 'NotFound' } 1 { 'Found' } default { 'Multiple' } }
    [pscustomobject]@{ Status = $status; Computers = $found; Pattern = $q; Message = '' }
}
function Get-ITCoreAccountState {
    <#
    .SYNOPSIS
    What needs attention on a user or computer account, from the properties AD returned.
    .OUTPUTS
    Disabled, Locked and PasswordExpired are true or false. Healthy is true when none of them is. Problems lists the active ones in the
    order the screens report them (Locked, Disabled, PasswordExpired).
    #>
    param([Parameter(Mandatory)]$Account)
    $locked = ($Account.LockedOut -eq $true)
    $disabled = ($Account.Enabled -eq $false)
    $expired = ($Account.PasswordExpired -eq $true)
    $problems = New-Object System.Collections.Generic.List[string]
    if ($locked) { $problems.Add('Locked') }
    if ($disabled) { $problems.Add('Disabled') }
    if ($expired) { $problems.Add('PasswordExpired') }
    [pscustomobject]@{ Locked = $locked; Disabled = $disabled; PasswordExpired = $expired; Healthy = ($problems.Count -eq 0); Problems = $problems.ToArray() }
}
function ConvertFrom-ITCorePasswordExpiryValue {
    <#
    .SYNOPSIS
    Turns msDS-UserPasswordExpiryTimeComputed into a date. Returns $null when the password never expires (or the value is empty), which
    is stored as 0x7FFFFFFFFFFFFFFF and makes FromFileTime throw.
    #>
    param($Value)
    if ($null -eq $Value) { return $null }
    try { $n = [int64]$Value } catch { return $null }
    if ($n -le 0 -or $n -ge [int64]::MaxValue) { return $null }
    try { return [datetime]::FromFileTime($n) } catch { return $null }
}
function Get-ITCorePasswordExpiry {
    <#
    .SYNOPSIS
    The date a user's password expires, or $null when it never does. Never throws.
    #>
    param([Parameter(Mandatory)][string]$Account)
    try {
        $u = Get-ADUser -Identity $Account -Properties 'msDS-UserPasswordExpiryTimeComputed' -ErrorAction Stop
        return (ConvertFrom-ITCorePasswordExpiryValue $u.'msDS-UserPasswordExpiryTimeComputed')
    }
    catch { return $null }
}
function Get-ITCoreGroupNames {
    <#
    .SYNOPSIS
    Names of the groups an account belongs to. An empty list when AD cannot say.
    #>
    param([Parameter(Mandatory)][string]$Identity)
    try { Get-ADPrincipalGroupMembership -Identity $Identity -ErrorAction Stop | ForEach-Object { [string]$_.Name } | Sort-Object }
    catch { return }
}
function Test-ITCoreComputerOnline {
    <#
    .SYNOPSIS
    True when the computer answers one ping within -TimeoutMs. A name that does not resolve is simply offline.
    #>
    param([Parameter(Mandatory)][string]$Name, [int]$TimeoutMs = 1500)
    if ($Global:ITCoreDemo) {
        return [bool]($Global:ITCoreDemoDirectory.Computers | Where-Object { $_.Name -eq $Name -and $_.Online })
    }
    $ping = New-Object System.Net.NetworkInformation.Ping
    try { return ($ping.Send($Name, $TimeoutMs).Status -eq [System.Net.NetworkInformation.IPStatus]::Success) }
    catch { return $false }
    finally { $ping.Dispose() }
}
