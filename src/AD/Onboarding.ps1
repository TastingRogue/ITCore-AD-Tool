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
    The account must change its password at first sign-in. Use -Disabled to hold it for activation by support.
    Returns an object with Sam, Created (bool) and Warnings (steps after creation that failed).
    Spec: Name, GivenName, Surname, Sam, Upn, Password (SecureString), Path (OU), GroupDn, ManagerName, Attributes (hashtable).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)]$Spec, [switch]$Disabled)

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
            -UserPrincipalName $Spec.Upn -Path $Spec.Path -AccountPassword $Spec.Password -Enabled (-not $Disabled) -ChangePasswordAtLogon $true @auth
        $result.Created = $true

        $attrs = Remove-ITCoreEmptyValues -Attributes $(if ($Spec.Attributes) { [hashtable]$Spec.Attributes } else { @{} })
        if ($Spec.ManagerName) {
            try {
                $managerName = [string]$Spec.ManagerName
                $found = @(Get-ADUser -Filter { DisplayName -eq $managerName } -Properties DistinguishedName -ErrorAction Stop @auth)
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

function New-ITCoreBulkOnboardingPlan {
    param([Parameter(Mandatory)][object[]]$Rows)

    $config = $Global:Config.onboarding
    if ($config.enabled -ne $true) { throw 'Onboarding is disabled in the configuration.' }
    foreach ($column in 'FullName', 'Country', 'Company', 'Department', 'Title') {
        if ($Rows[0].PSObject.Properties.Name -notcontains $column) { throw "Missing onboarding CSV column: $column" }
    }

    $path = [string]$Global:Config.ou.employees
    $auth = Get-ITCoreAuth
    [void](Get-ADObject -Identity $path -ErrorAction Stop @auth)
    $settings = Get-ITCoreNamingSettings
    $reservedNames = @{}
    $reservedAccounts = @{}
    $reservedAddresses = @{}
    $groups = @{}

    for ($index = 0; $index -lt $Rows.Count; $index++) {
        $row = $Rows[$index]
        $fullName = ([string]$row.FullName).Trim()
        $countryCode = ([string]$row.Country).Trim()
        $companyName = ([string]$row.Company).Trim()
        $departmentCode = ([string]$row.Department).Trim()
        $title = ([string]$row.Title).Trim()
        $manager = ([string]$row.Manager).Trim()
        $item = [pscustomobject]@{
            Row = $index + 1; Action = 'CreateUser'; Identity = ''; FullName = $fullName
            Mail = ''; UPN = ''; OU = $path; Group = ''; Status = 'Invalid'; Reason = ''; Result = ''; Spec = $null
        }

        try {
            if (-not $fullName -or -not $countryCode -or -not $companyName -or -not $departmentCode -or -not $title) {
                throw 'FullName, Country, Company, Department and Title are required.'
            }
            $country = $config.countries | Where-Object { $_.code -eq $countryCode } | Select-Object -First 1
            $company = $config.companies | Where-Object { $_.name -eq $companyName } | Select-Object -First 1
            $department = $config.departments | Where-Object { $_.code -eq $departmentCode } | Select-Object -First 1
            if (-not $country) { throw "Unknown country code: $countryCode" }
            if (-not $company) { throw "Unknown company: $companyName" }
            if ($country.companies -and $country.companies -notcontains $company.name) { throw "Company is not configured for $countryCode`: $companyName" }
            if (-not $department) { throw "Unknown department code: $departmentCode" }
            if ($department.titles -notcontains $title) { throw "Title is not configured for $departmentCode`: $title" }
            if ($manager -and $department.managers -notcontains $manager) { throw "Manager is not configured for $departmentCode`: $manager" }

            if (-not $groups.ContainsKey($country.code)) {
                $groupDn = "CN=$($country.groupName),$($config.groupContainer)"
                $groups[$country.code] = (Get-ADGroup -Identity $groupDn -ErrorAction Stop @auth).DistinguishedName
                if (-not $groups[$country.code]) { $groups.Remove($country.code); throw "Group not found: $groupDn" }
            }
            $item.Group = $groups[$country.code]

            $option = Get-ITCoreNameOptions -FullName $fullName -Settings $settings | Where-Object {
                $_.Available -and -not $reservedAccounts.ContainsKey($_.Sam) -and
                -not $reservedAddresses.ContainsKey($_.Mail) -and -not $reservedAddresses.ContainsKey($_.Upn)
            } | Select-Object -First 1
            if (-not $option) { throw 'No available account name and email address for this row.' }
            $name = $option.Name
            if ($reservedNames.ContainsKey($name)) { throw "Name duplicates row $($reservedNames[$name]) in the employee OU." }
            if (Get-ADObject -Filter { Name -eq $name } -SearchBase $path -SearchScope OneLevel -ResultSetSize 1 -ErrorAction Stop @auth) {
                throw "Name already exists in the employee OU: $name"
            }

            $item.Identity = $option.Sam
            $item.Mail = $option.Mail
            $item.UPN = $option.Upn
            $item.Spec = [pscustomobject]@{
                Name = $name; GivenName = $option.GivenName; Surname = $option.Surname; Sam = $option.Sam
                Upn = $option.Upn; Mail = $option.Mail; Path = $path; GroupDn = $item.Group
                ManagerName = $manager; Password = $null
                Attributes = @{
                    DisplayName = $option.DisplayName; mail = $option.Mail; proxyAddresses = "SMTP:$($option.Mail)"
                    c = [string]$country.code; company = [string]$company.name; department = [string]$department.code
                    title = $title; physicalDeliveryOfficeName = [string]$company.office; telephoneNumber = [string]$config.companyPhone
                }
            }
            $reservedNames[$name] = $item.Row
            $reservedAccounts[$option.Sam] = $true
            $reservedAddresses[$option.Mail] = $true
            $reservedAddresses[$option.Upn] = $true
            $item.Status = 'Ready'
        }
        catch { $item.Reason = $_.Exception.Message }
        $item
    }
}

function Invoke-ITCoreBulkEmployee {
    param([Parameter(Mandatory)]$Spec)

    Assert-ITCoreCanWrite -Action 'Create user'
    if ($Global:Config.onboarding.enabled -ne $true -or $Spec.Path -ne $Global:Config.ou.employees) {
        throw 'Onboarding settings changed. Open the CSV again to refresh the preview.'
    }
    if ($Global:ITCoreDryRun) {
        Write-ITCoreLog -Level DRYRUN -Message "Create user : $($Spec.Sam) (no changes made)"
        return 'DryRun (no change)'
    }

    # Keep the approved identity. If it became occupied, fail the row and request a new preview.
    $conflict = Get-ITCoreIdentityConflict -Mail $Spec.Mail -Upn $Spec.Upn
    if ($conflict) { throw $conflict }
    if (Test-ITCoreSamTaken -Sam $Spec.Sam) { throw "Account name is now in use: $($Spec.Sam)" }

    $length = if ($Global:Config.onboarding.initialPasswordLength) { [int]$Global:Config.onboarding.initialPasswordLength } else { 14 }
    $password = (New-ITCoreInitialPassword -Length $length -Prefix ([string]$Global:Config.onboarding.initialPasswordPrefix)).Secure
    try {
        $Spec.Password = $password
        $result = New-ITCoreEmployee -Spec $Spec -Disabled -Confirm:$false
    }
    finally {
        $Spec.Password = $null
        $password.Dispose()
    }
    if (-not $result.Created) { throw "Account could not be created: $($Spec.Sam)" }
    if ($result.Warnings.Count) { return ('Warning: Created disabled. ' + ($result.Warnings -join ' ')) }
    return 'OK (created disabled)'
}
