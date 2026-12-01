# ITCore - Microsoft 365 licenses through the Microsoft Graph PowerShell SDK.
# Replaces the MSOnline module, which Microsoft retired in 2025.
# Optional modules (install once, per user, no admin rights needed):
#   Install-Module Microsoft.Graph.Authentication, Microsoft.Graph.Users, Microsoft.Graph.Users.Actions, Microsoft.Graph.Identity.DirectoryManagement -Scope CurrentUser
# Objects returned keep the property names the old MSOnline code used (UserPrincipalName, BlockCredential,
# Office, isLicensed, Licenses[].AccountSkuId) so the UI code did not have to change shape.
# AccountSkuId now holds the SKU part number (for example ENTERPRISEPACK).

$Global:ITCoreGraphModules = @('Microsoft.Graph.Authentication', 'Microsoft.Graph.Users', 'Microsoft.Graph.Users.Actions', 'Microsoft.Graph.Identity.DirectoryManagement')

function Test-ITCoreGraphInstalled {
    foreach ($m in $Global:ITCoreGraphModules) { if (-not (Get-Module -ListAvailable -Name $m)) { return $false } }
    return $true
}

function Get-ITCoreGraphInstallHint {
    return "Install-Module $($Global:ITCoreGraphModules -join ', ') -Scope CurrentUser"
}

function Connect-ITCoreGraph {
    <#
    .SYNOPSIS
    Signs in to Microsoft Graph once (interactive, works with MFA). Read-only roles ask for read-only scopes.
    #>
    if (-not (Test-ITCoreGraphInstalled)) { throw "The Microsoft Graph PowerShell modules are not installed. Run: $(Get-ITCoreGraphInstallHint)" }
    $ctx = Get-MgContext
    if ($ctx) { return }
    $scopes = if ($Global:ITCoreRole -eq 'readonly') { @('User.Read.All', 'Organization.Read.All') } else { @('User.ReadWrite.All', 'Organization.Read.All') }
    Connect-MgGraph -Scopes $scopes -NoWelcome | Out-Null
    Write-ITCoreLog -Level AUDIT -Message "Microsoft Graph sign-in : scopes $($scopes -join ',')"
}

function ConvertTo-ITCoreODataString {
    # Escapes a value for use inside single quotes of an OData $filter.
    param([Parameter(Mandatory)][string]$Value)
    return $Value.Replace("'", "''")
}

function Get-ITCoreM365Skus {
    Connect-ITCoreGraph
    Get-MgSubscribedSku -All | ForEach-Object {
        [pscustomobject]@{
            AccountSkuId  = $_.SkuPartNumber
            SkuId         = [string]$_.SkuId
            ActiveUnits   = [int]$_.PrepaidUnits.Enabled
            ConsumedUnits = [int]$_.ConsumedUnits
        }
    }
}

function ConvertTo-ITCoreM365User {
    param($GraphUser, $Skus)
    if ($null -eq $GraphUser) { return $null }
    $byId = @{}; foreach ($s in @($Skus)) { $byId[[string]$s.SkuId] = $s.AccountSkuId }
    $licenses = foreach ($a in @($GraphUser.AssignedLicenses)) {
        $id = [string]$a.SkuId
        [pscustomobject]@{ AccountSkuId = $(if ($byId.ContainsKey($id)) { $byId[$id] } else { $id }); SkuId = $id }
    }
    [pscustomobject]@{
        Id                = [string]$GraphUser.Id
        UserPrincipalName = [string]$GraphUser.UserPrincipalName
        DisplayName       = [string]$GraphUser.DisplayName
        BlockCredential   = -not [bool]$GraphUser.AccountEnabled
        Office            = [string]$GraphUser.OfficeLocation
        UsageLocation     = [string]$GraphUser.UsageLocation
        isLicensed        = (@($licenses).Count -gt 0)
        Licenses          = @($licenses)
    }
}

$Global:ITCoreGraphUserProps = 'Id', 'DisplayName', 'UserPrincipalName', 'AccountEnabled', 'OfficeLocation', 'UsageLocation', 'AssignedLicenses'

function Find-ITCoreM365User {
    <#
    .SYNOPSIS
    Users whose display name, UPN or mail starts with the text. Returns an array (possibly empty).
    #>
    param([Parameter(Mandatory)][string]$Search)
    Connect-ITCoreGraph
    $s = ConvertTo-ITCoreODataString $Search.Trim()
    $filter = "startswith(displayName,'$s') or startswith(userPrincipalName,'$s') or startswith(mail,'$s')"
    $skus = @(Get-ITCoreM365Skus)
    @(Get-MgUser -Filter $filter -Property $Global:ITCoreGraphUserProps -Top 25) | ForEach-Object { ConvertTo-ITCoreM365User -GraphUser $_ -Skus $skus }
}

function Get-ITCoreM365User {
    param([Parameter(Mandatory)][string]$Upn)
    Connect-ITCoreGraph
    $skus = @(Get-ITCoreM365Skus)
    ConvertTo-ITCoreM365User -GraphUser (Get-MgUser -UserId $Upn -Property $Global:ITCoreGraphUserProps) -Skus $skus
}

function Resolve-ITCoreM365Sku {
    param([Parameter(Mandatory)][string]$License)
    $sku = @(Get-ITCoreM365Skus) | Where-Object { $_.AccountSkuId -eq $License } | Select-Object -First 1
    if ($null -eq $sku) { throw "License '$License' was not found in this tenant." }
    return $sku
}

function Add-ITCoreM365License {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Upn,
        [Parameter(Mandatory)][string]$License,
        [string]$Office
    )
    $skip = -not $PSCmdlet.ShouldProcess($Upn, "Assign license $License")
    Invoke-ITCoreAudited -Action "Assign license $License" -Target $Upn -WhatIfMode:$skip -ScriptBlock {
        Connect-ITCoreGraph
        $sku = Resolve-ITCoreM365Sku -License $License
        if (($sku.ActiveUnits - $sku.ConsumedUnits) -lt 1) { throw "There are no free units of $License." }
        $user = Get-ITCoreM365User -Upn $Upn
        if ($user.Licenses.AccountSkuId -contains $License) { return }

        if ([string]::IsNullOrWhiteSpace($user.UsageLocation)) {
            $loc = @($Global:Config.integrations.office365.usageLocations) | Where-Object { $Office -like ($_.officePrefix + '-*') } | Select-Object -First 1
            if (-not $loc) { throw "The user has no usage location and none could be derived from the office '$Office'. Set it in Microsoft 365 or add it to integrations.office365.usageLocations." }
            Update-MgUser -UserId $user.Id -UsageLocation $loc.usageLocation
        }
        Set-MgUserLicense -UserId $user.Id -AddLicenses @(@{ SkuId = $sku.SkuId }) -RemoveLicenses @() | Out-Null
    }
}

function Remove-ITCoreM365License {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Upn,
        [Parameter(Mandatory)][string]$License
    )
    $skip = -not $PSCmdlet.ShouldProcess($Upn, "Remove license $License")
    Invoke-ITCoreAudited -Action "Remove license $License" -Target $Upn -WhatIfMode:$skip -ScriptBlock {
        Connect-ITCoreGraph
        $sku = Resolve-ITCoreM365Sku -License $License
        $user = Get-ITCoreM365User -Upn $Upn
        if ($user.Licenses.SkuId -notcontains $sku.SkuId) { return }
        Set-MgUserLicense -UserId $user.Id -AddLicenses @() -RemoveLicenses @($sku.SkuId) | Out-Null
    }
}

function Remove-ITCoreM365AllLicenses {
    <#
    .SYNOPSIS
    Removes every license of a user (used by offboarding). Returns the names that were removed.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Upn)
    Connect-ITCoreGraph
    $user = Get-ITCoreM365User -Upn $Upn
    $names = @($user.Licenses | ForEach-Object { $_.AccountSkuId })
    if ($names.Count -eq 0) { return @() }
    $skip = -not $PSCmdlet.ShouldProcess($Upn, "Remove all licenses ($($names -join ', '))")
    Invoke-ITCoreAudited -Action 'Remove all licenses' -Target $Upn -WhatIfMode:$skip -ScriptBlock {
        Set-MgUserLicense -UserId $user.Id -AddLicenses @() -RemoveLicenses @($user.Licenses | ForEach-Object { $_.SkuId }) | Out-Null
    }
    return $names
}
