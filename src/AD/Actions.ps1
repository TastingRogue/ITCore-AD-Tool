# ITCore - Active Directory write operations.
# One function per action. Every action:
#   - uses the stored admin credential when one exists (otherwise the current Windows identity),
#   - supports -WhatIf and the global dry-run switch ($Global:ITCoreDryRun),
#   - writes an audit line to the log, and rethrows errors so the UI can show them.
# Requires: $Global:Config (see Config.ps1) and Write-ITCoreLog (see Logging.ps1).

function Initialize-ITCoreAdminCredential {
    <#
    .SYNOPSIS
    Loads the credential saved at login into $Global:Creds. Sets $Global:Use_Creds_Status accordingly.
    #>
    $Global:Use_Creds_Status = $false
    $Global:Creds = $null
    if ($Global:ITCoreDemo) { return }
    if ((Test-Path -LiteralPath $Global:File_User) -and (Test-Path -LiteralPath $Global:File)) {
        try {
            $Global:Admin_User_Name = (Get-Content -LiteralPath $Global:File_User -Raw).Trim()
            $secure = (Get-Content -LiteralPath $Global:File -Raw).Trim() | ConvertTo-SecureString
            $Global:Creds = New-Object -TypeName System.Management.Automation.PSCredential -ArgumentList $Global:Admin_User_Name, $secure
            $Global:Use_Creds_Status = $true
            try { $Global:ITCoreRole = Read-ITCoreRole -UserName $Global:Admin_User_Name }
            catch { $Global:ITCoreRole = 'readonly' }
        }
        catch {
            Write-ITCoreLog -Level WARN -Message "Stored credential could not be read: $($_.Exception.Message)"
        }
    }
}

function Get-ITCoreAuth {
    # Splat table for AD cmdlets: @{ Credential = ... } or empty.
    if ($Global:Use_Creds_Status -eq $true -and $null -ne $Global:Creds) { return @{ Credential = $Global:Creds } }
    return @{}
}

function Invoke-ITCoreAudited {
    # Runs $ScriptBlock and logs the outcome. Returns without running when in dry-run mode.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Action,
        [Parameter(Mandatory)][string]$Target,
        [Parameter(Mandatory)][scriptblock]$ScriptBlock,
        [switch]$WhatIfMode,
        [switch]$DelegatedUserAction
    )
    Assert-ITCoreCanWrite -Action $Action -DelegatedUserAction:$DelegatedUserAction
    if ($WhatIfMode -or $Global:ITCoreDryRun -or $Global:ITCoreDemo) {
        Write-ITCoreLog -Level DRYRUN -Message "$Action : $Target (no changes made)"
        return
    }
    try {
        & $ScriptBlock
        Write-ITCoreLog -Level AUDIT -Message "$Action : $Target : OK"
    }
    catch {
        Write-ITCoreLog -Level ERROR -Message "$Action : $Target : $($_.Exception.Message)"
        throw
    }
}

function Disable-ITCoreComputer {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Name)
    $target = $Name
    $auth = Get-ITCoreAuth
    $ou = $Global:Config.ou.disabledComputers
    $skip = -not $PSCmdlet.ShouldProcess($target, "Disable computer and move to $ou")
    Invoke-ITCoreAudited -Action 'Disable computer' -Target $target -WhatIfMode:$skip -ScriptBlock {
        Get-ADComputer -Identity $Name | Disable-ADAccount @auth
        Get-ADComputer -Identity $Name | Move-ADObject -TargetPath $ou @auth
    }
}

function Enable-ITCoreComputer {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Name)
    $auth = Get-ITCoreAuth
    $ou = $Global:Config.ou.computers
    $skip = -not $PSCmdlet.ShouldProcess($Name, "Enable computer and move to $ou")
    Invoke-ITCoreAudited -Action 'Enable computer' -Target $Name -WhatIfMode:$skip -ScriptBlock {
        Get-ADComputer -Identity $Name | Enable-ADAccount @auth
        Get-ADComputer -Identity $Name | Move-ADObject -TargetPath $ou @auth
    }
}

function Remove-ITCoreComputer {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Name)
    $auth = Get-ITCoreAuth
    $skip = -not $PSCmdlet.ShouldProcess($Name, 'Delete computer account')
    Invoke-ITCoreAudited -Action 'Delete computer' -Target $Name -WhatIfMode:$skip -ScriptBlock {
        Remove-ADComputer -Identity $Name -Confirm:$false @auth
    }
}

function Remove-ITCoreUser {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$User)
    $auth = Get-ITCoreAuth
    $skip = -not $PSCmdlet.ShouldProcess($User, 'Delete user account')
    Invoke-ITCoreAudited -Action 'Delete user' -Target $User -WhatIfMode:$skip -ScriptBlock {
        Remove-ADUser -Identity $User -Confirm:$false @auth
    }
}

function Unlock-ITCoreAccount {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Identity, [switch]$UserAccount)
    $auth = Get-ITCoreAuth
    $resolvedIdentity = $Identity
    if ($Global:ITCoreRole -eq 'delegated' -and $UserAccount) { $resolvedIdentity = Get-ITCoreDelegatedUserTarget -Identity $Identity -Action UnlockUser }
    $skip = -not $PSCmdlet.ShouldProcess($Identity, 'Unlock account')
    Invoke-ITCoreAudited -Action 'Unlock account' -Target $Identity -WhatIfMode:$skip -DelegatedUserAction:$UserAccount -ScriptBlock {
        Unlock-ADAccount -Identity $resolvedIdentity @auth
    }
}

function Set-ITCorePassword {
    # The new password is never logged.
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$User,
        [Parameter(Mandatory)][SecureString]$NewPassword
    )
    $auth = Get-ITCoreAuth
    $skip = -not $PSCmdlet.ShouldProcess($User, 'Reset password')
    $delegated = $Global:ITCoreRole -eq 'delegated'
    $resolvedIdentity = if ($delegated) { Get-ITCoreDelegatedUserTarget -Identity $User -Action ResetPassword } else { $User }
    Invoke-ITCoreAudited -Action 'Reset password' -Target $User -WhatIfMode:$skip -DelegatedUserAction -ScriptBlock {
        Get-ADUser -Identity $resolvedIdentity @auth | Set-ADAccountPassword -NewPassword $NewPassword -Reset @auth
    }
}

function Disable-ITCoreEmployee {
    # Disables the user, clears 'company', moves to the disabled OU and removes the groups
    # that match offboarding.groupRemovalPattern.
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$User)
    $auth = Get-ITCoreAuth
    $ou = $Global:Config.ou.disabledEmployees
    $pattern = $Global:Config.offboarding.groupRemovalPattern
    $skip = -not $PSCmdlet.ShouldProcess($User, "Disable user, move to $ou and remove groups like '$pattern'")
    Invoke-ITCoreAudited -Action 'Disable user' -Target $User -WhatIfMode:$skip -ScriptBlock {
        Disable-ADAccount -Identity $User @auth
        Set-ADUser -Identity $User -Clear 'company' @auth
        $groups = (Get-ADUser -Identity $User -Properties memberof @auth).memberof
        Get-ADUser -Identity $User | Move-ADObject -TargetPath $ou @auth
        foreach ($groupDn in $groups) {
            if ($groupDn -like $pattern) {
                Remove-ADGroupMember -Identity $groupDn -Members $User -Confirm:$false @auth
            }
        }
    }
}

function Enable-ITCoreEmployee {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$User)
    $auth = Get-ITCoreAuth
    $ou = $Global:Config.ou.employees
    $skip = -not $PSCmdlet.ShouldProcess($User, "Enable user and move to $ou")
    Invoke-ITCoreAudited -Action 'Enable user' -Target $User -WhatIfMode:$skip -ScriptBlock {
        Enable-ADAccount -Identity $User @auth
        Get-ADUser -Identity $User | Move-ADObject -TargetPath $ou @auth
    }
}
