# ITCore - creating employees: initial password and the audited creation itself. (Account and e-mail names: Naming.ps1.)
# The UI collects values and builds a "spec"; everything here is independent from WPF so it can be tested.
# Requires: $Global:Config, Invoke-ITCoreAudited (Actions.ps1), the ActiveDirectory module.

# ---- initial password -----------------------------------------------------------------------

function Get-ITCoreRandomIndex {
    # Uniform random integer in [0, max) from the system cryptographic generator (no modulo bias).
    param([Parameter(Mandatory)][ValidateRange(1, 65536)][int]$Max)
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $bytes = New-Object byte[] 4
        $limit = [uint32]([uint32]::MaxValue - ([uint32]::MaxValue % [uint32]$Max))
        while ($true) {
            $rng.GetBytes($bytes)
            $v = [BitConverter]::ToUInt32($bytes, 0)
            if ($v -lt $limit) { return [int]($v % [uint32]$Max) }
        }
    }
    finally { $rng.Dispose() }
}

function New-ITCoreInitialPassword {
    <#
    .SYNOPSIS
    Random initial password with at least two characters of each class and no look-alike characters (0 O 1 l I).
    -Length is the length of the random part; -Prefix (optional) is prepended.
    #>
    param(
        [ValidateRange(12, 64)][int]$Length = 14,
        [string]$Prefix = ''
    )
    $sets = @('abcdefghjkmnpqrstuvwxyz', 'ABCDEFGHJKLMNPQRSTUVWXYZ', '23456789', '!#$%&*+-=?@')
    $chars = New-Object System.Collections.Generic.List[char]
    foreach ($s in $sets) { 1..2 | ForEach-Object { $chars.Add($s[(Get-ITCoreRandomIndex -Max $s.Length)]) } }
    $all = -join $sets
    while ($chars.Count -lt $Length) { $chars.Add($all[(Get-ITCoreRandomIndex -Max $all.Length)]) }
    for ($i = $chars.Count - 1; $i -gt 0; $i--) {
        $j = Get-ITCoreRandomIndex -Max ($i + 1)
        $t = $chars[$i]; $chars[$i] = $chars[$j]; $chars[$j] = $t
    }
    $plain = $Prefix + (-join $chars)
    [pscustomobject]@{ Plain = $plain; Secure = (ConvertTo-SecureString $plain -AsPlainText -Force) }
}

# ---- creating the employee ------------------------------------------------------------------

function Remove-ITCoreEmptyValues {
    # Set-ADUser -Replace fails on empty or null values, so they are dropped before the call.
    param([hashtable]$Attributes)
    $clean = @{}
    foreach ($k in $Attributes.Keys) {
        $v = $Attributes[$k]
        if ($null -eq $v) { continue }
        if ($v -is [string] -and [string]::IsNullOrWhiteSpace($v)) { continue }
        $clean[$k] = $v
    }
    return $clean
}

function New-ITCoreEmployee {
    <#
    .SYNOPSIS
    Creates the AD account, sets its attributes and adds it to the country group.
    The account is created enabled and must change its password at first sign-in.
    Returns an object with Sam, Created (bool) and Warnings (steps after creation that failed).
    Spec: Name, GivenName, Surname, Sam, Upn, Password (SecureString), Path (OU), GroupDn, ManagerName, Attributes (hashtable).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)]$Spec)

    foreach ($required in 'Name', 'GivenName', 'Surname', 'Sam', 'Upn', 'Path') {
        if ([string]::IsNullOrWhiteSpace([string]$Spec.$required)) { throw "The employee spec is missing '$required'." }
    }
    if ($Spec.Password -isnot [securestring]) { throw "The employee spec needs a Password of type SecureString." }
    if ([string]$Spec.Sam -notmatch '^[A-Za-z0-9][A-Za-z0-9.\-]{0,19}$') { throw "SamAccountName '$($Spec.Sam)' is not valid (letters, digits, '.' and '-', up to 20 characters)." }

    $auth = Get-ITCoreAuth
    $result = [pscustomobject]@{ Sam = [string]$Spec.Sam; Created = $false; Warnings = New-Object System.Collections.Generic.List[string] }
    $skip = -not $PSCmdlet.ShouldProcess($Spec.Sam, "Create user in $($Spec.Path)")

    Invoke-ITCoreAudited -Action 'Create user' -Target $Spec.Sam -WhatIfMode:$skip -ScriptBlock {
        New-ADUser -Name $Spec.Name -GivenName $Spec.GivenName -Surname $Spec.Surname -SamAccountName $Spec.Sam `
            -UserPrincipalName $Spec.Upn -Path $Spec.Path -AccountPassword $Spec.Password -Enabled $true -ChangePasswordAtLogon $true @auth
        $result.Created = $true

        $attrs = Remove-ITCoreEmptyValues -Attributes $(if ($Spec.Attributes) { [hashtable]$Spec.Attributes } else { @{} })
        if ($Spec.ManagerName) {
            try {
                $found = @(Get-ADUser -Filter { DisplayName -eq $Spec.ManagerName } -Properties DistinguishedName)
                if ($found.Count -eq 1) { $attrs['manager'] = $found[0].DistinguishedName }
                else { $result.Warnings.Add("Manager '$($Spec.ManagerName)' matched $($found.Count) accounts, so no manager was set.") }
            }
            catch { $result.Warnings.Add("Manager lookup failed: $($_.Exception.Message)") }
        }
        if ($attrs.Count -gt 0) {
            try { Set-ADUser -Identity $Spec.Sam -Replace $attrs @auth }
            catch { $result.Warnings.Add("Attributes were not set: $($_.Exception.Message)") }
        }
        if ($Spec.GroupDn) {
            try { Add-ADGroupMember -Identity $Spec.GroupDn -Members $Spec.Sam -Confirm:$false @auth }
            catch { $result.Warnings.Add("Could not add to group '$($Spec.GroupDn)': $($_.Exception.Message)") }
        }
        foreach ($w in $result.Warnings) { Write-ITCoreLog -Level WARN -Message "Create user $($Spec.Sam): $w" }
    }
    return $result
}
