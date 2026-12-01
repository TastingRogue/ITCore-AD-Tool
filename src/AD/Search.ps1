# ITCore - search users and computers in one place. Read-only.
# Requires the ActiveDirectory module and $Global:Config.

function ConvertTo-ITCoreSearchText {
    <#
    .SYNOPSIS
    Cleans what the administrator typed before it goes into a directory filter. Only letters, digits, spaces and . _ - @ ' remain,
    so wildcards and filter syntax cannot be injected. Returns '' when nothing usable is left.
    #>
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $clean = ($Text -replace "[^\p{L}\p{Nd} ._\-@']", '').Trim()
    if ($clean.Length -gt 64) { $clean = $clean.Substring(0, 64) }
    return $clean
}

function Get-ITCoreUserStatus {
    param($User)
    if ($User.Enabled -eq $false) { return 'Disabled' }
    if ($User.LockedOut -eq $true) { return 'Locked' }
    return 'Enabled'
}

function Search-ITCoreDirectory {
    <#
    .SYNOPSIS
    Finds users and/or computers whose name, account, mail or UPN contains the text.
    Returns objects with Type, Account, Name, Detail, Status.
    #>
    param(
        [Parameter(Mandatory)][string]$Text,
        [ValidateSet('All', 'Users', 'Computers')][string]$Scope = 'All',
        [ValidateRange(1, 200)][int]$Max = 50
    )
    $clean = ConvertTo-ITCoreSearchText -Text $Text
    if ($clean.Length -lt 2) { throw 'Type at least 2 characters to search.' }
    $pattern = "*$clean*"
    $rows = New-Object System.Collections.Generic.List[object]

    if ($Scope -in 'All', 'Users') {
        $users = @(Get-ADUser -Filter {
                (Name -like $pattern) -or (SamAccountName -like $pattern) -or (DisplayName -like $pattern) -or (UserPrincipalName -like $pattern) -or (mail -like $pattern)
            } -Properties Enabled, LockedOut, Department, Mail -ResultSetSize $Max | Where-Object { $_ })
        foreach ($u in $users) {
            $rows.Add([pscustomobject]@{
                    Type    = 'User'
                    Account = [string]$u.SamAccountName
                    Name    = [string]$u.Name
                    Detail  = (@($u.Department, $u.Mail) | Where-Object { $_ }) -join ' - '
                    Status  = Get-ITCoreUserStatus -User $u
                })
        }
    }
    if ($Scope -in 'All', 'Computers') {
        $computers = @(Get-ADComputer -Filter { (Name -like $pattern) -or (DNSHostName -like $pattern) } -Properties Enabled, OperatingSystem -ResultSetSize $Max | Where-Object { $_ })
        foreach ($c in $computers) {
            $rows.Add([pscustomobject]@{
                    Type    = 'Computer'
                    Account = [string]$c.Name
                    Name    = [string]$c.Name
                    Detail  = [string]$c.OperatingSystem
                    Status  = $(if ($c.Enabled -eq $false) { 'Disabled' } else { 'Enabled' })
                })
        }
    }
    return @($rows | Sort-Object Type, Account)
}
