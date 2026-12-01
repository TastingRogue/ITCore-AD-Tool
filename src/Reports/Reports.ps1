# ITCore - read-only reports. None of these functions change the directory.
# Requires $Global:Config and the ActiveDirectory module.

function Get-ITCoreInactiveUsers {
    <#
    .SYNOPSIS
    Enabled employees whose last logon is older than -Days (or who never logged on and were created before that).
    LastLogonDate is replicated roughly every 14 days, so treat the result as approximate.
    #>
    param([ValidateRange(1, 3650)][int]$Days = 90)
    $cutoff = (Get-Date).AddDays(-$Days)
    Get-ADUser -SearchBase $Global:Config.ou.employees -Filter 'Enabled -eq $true' -Properties LastLogonDate, whenCreated, Department, Mail |
        Where-Object {
            $last = if ($_.LastLogonDate) { $_.LastLogonDate } else { $_.whenCreated }
            $last -lt $cutoff
        } |
        ForEach-Object {
            $last = if ($_.LastLogonDate) { $_.LastLogonDate } else { $_.whenCreated }
            [pscustomobject]@{
                Account      = $_.SamAccountName
                Name         = $_.Name
                Department   = $_.Department
                Mail         = $_.Mail
                LastLogon    = if ($_.LastLogonDate) { $_.LastLogonDate.ToString('yyyy-MM-dd') } else { 'never' }
                DaysInactive = [int]((Get-Date) - $last).TotalDays
            }
        } | Sort-Object DaysInactive -Descending
}

function Get-ITCoreExpiringPasswords {
    <#
    .SYNOPSIS
    Enabled employees whose password expires within -Days (already expired ones are included with a negative DaysLeft).
    #>
    param([ValidateRange(1, 365)][int]$Days = 14)
    $limit = (Get-Date).AddDays($Days)
    Get-ADUser -SearchBase $Global:Config.ou.employees -Filter 'Enabled -eq $true -and PasswordNeverExpires -eq $false' `
        -Properties 'msDS-UserPasswordExpiryTimeComputed', PasswordLastSet, Mail, Department |
        ForEach-Object {
            $raw = $_.'msDS-UserPasswordExpiryTimeComputed'
            # 0x7FFFFFFFFFFFFFFF means the password never expires
            if ($null -eq $raw -or $raw -le 0 -or $raw -ge [int64]::MaxValue) { return }
            $expires = [datetime]::FromFileTime($raw)
            if ($expires -le $limit) {
                [pscustomobject]@{
                    Account    = $_.SamAccountName
                    Name       = $_.Name
                    Department = $_.Department
                    Mail       = $_.Mail
                    Expires    = $expires.ToString('yyyy-MM-dd')
                    DaysLeft   = [int][math]::Floor(($expires - (Get-Date)).TotalDays)
                }
            }
        } | Sort-Object DaysLeft
}

function Get-ITCoreLockedUsers {
    Search-ADAccount -LockedOut -UsersOnly -SearchBase $Global:Config.ou.employees |
        ForEach-Object {
            [pscustomobject]@{
                Account   = $_.SamAccountName
                Name      = $_.Name
                LastLogon = if ($_.LastLogonDate) { $_.LastLogonDate.ToString('yyyy-MM-dd') } else { 'never' }
            }
        } | Sort-Object Account
}

function ConvertTo-ITCoreSafeCsvValue {
    # Spreadsheet applications run cells that start with = + - @ as formulas. A leading quote disables that.
    param($Value)
    if ($null -eq $Value) { return '' }
    $text = [string]$Value
    if ($text -match '^[=+\-@\t\r]') { return "'" + $text }
    return $text
}

function Export-ITCoreReport {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Data,
        [Parameter(Mandatory)][string]$Path
    )
    $safe = foreach ($row in $Data) {
        $copy = [ordered]@{}
        foreach ($p in $row.PSObject.Properties) { $copy[$p.Name] = ConvertTo-ITCoreSafeCsvValue $p.Value }
        [pscustomobject]$copy
    }
    if (-not $safe) { [IO.File]::WriteAllText($Path, ''); return }
    $safe | Export-Csv -LiteralPath $Path -NoTypeInformation -Encoding UTF8
    Write-ITCoreLog -Level AUDIT -Message "Report exported : $(Split-Path $Path -Leaf) : $(@($Data).Count) rows"
}

function Get-ITCoreInactiveComputers {
    <#
    .SYNOPSIS
    Enabled computer accounts that have not signed in to the domain for -Days (or never did and were created before that).
    #>
    param([ValidateRange(1, 3650)][int]$Days = 90)
    $cutoff = (Get-Date).AddDays(-$Days)
    Get-ADComputer -SearchBase $Global:Config.ou.computers -Filter 'Enabled -eq $true' -Properties LastLogonDate, whenCreated, OperatingSystem |
        ForEach-Object {
            $last = if ($_.LastLogonDate) { $_.LastLogonDate } else { $_.whenCreated }
            if ($last -lt $cutoff) {
                [pscustomobject]@{
                    Account         = $_.Name
                    OperatingSystem = $_.OperatingSystem
                    LastLogon       = if ($_.LastLogonDate) { $_.LastLogonDate.ToString('yyyy-MM-dd') } else { 'never' }
                    DaysInactive    = [int]((Get-Date) - $last).TotalDays
                }
            }
        } | Sort-Object DaysInactive -Descending
}
function Get-ITCorePasswordNeverExpires {
    <#
    .SYNOPSIS
    Enabled employees whose password is set to never expire.
    #>
    Get-ADUser -SearchBase $Global:Config.ou.employees -Filter 'Enabled -eq $true -and PasswordNeverExpires -eq $true' -Properties PasswordLastSet, Mail, Department |
        ForEach-Object {
            [pscustomobject]@{
                Account         = $_.SamAccountName
                Name            = $_.Name
                Department      = $_.Department
                Mail            = $_.Mail
                PasswordLastSet = if ($_.PasswordLastSet) { $_.PasswordLastSet.ToString('yyyy-MM-dd') } else { 'never' }
            }
        } | Sort-Object Account
}
function Get-ITCoreNewAccounts {
    <#
    .SYNOPSIS
    Employees created in the last -Days days, newest first.
    #>
    param([ValidateRange(1, 3650)][int]$Days = 30)
    $since = (Get-Date).AddDays(-$Days)
    Get-ADUser -SearchBase $Global:Config.ou.employees -Filter 'whenCreated -ge $since' -Properties whenCreated, Mail, Department |
        Where-Object { $_.whenCreated -ge $since } |
        ForEach-Object {
            [pscustomobject]@{
                Account    = $_.SamAccountName
                Name       = $_.Name
                Department = $_.Department
                Mail       = $_.Mail
                Created    = $_.whenCreated.ToString('yyyy-MM-dd')
            }
        } | Sort-Object Created -Descending
}
function Get-ITCoreDisabledNotMoved {
    <#
    .SYNOPSIS
    Disabled users that are still inside the employees OU. Offboarding normally moves them to the disabled OU.
    #>
    Get-ADUser -SearchBase $Global:Config.ou.employees -Filter 'Enabled -eq $false' -Properties Mail, Department, whenChanged |
        ForEach-Object {
            [pscustomobject]@{
                Account    = $_.SamAccountName
                Name       = $_.Name
                Department = $_.Department
                Mail       = $_.Mail
                Changed    = if ($_.whenChanged) { $_.whenChanged.ToString('yyyy-MM-dd') } else { '' }
            }
        } | Sort-Object Account
}
function Get-ITCorePrivilegedMembers {
    <#
    .SYNOPSIS
    Members (nested ones included) of every group listed in access.protectedGroups.
    #>
    foreach ($group in @($Global:Config.access.protectedGroups | Where-Object { $_ })) {
        try { $members = @(Get-ADGroupMember -Identity $group -Recursive -ErrorAction Stop) }
        catch {
            [pscustomobject]@{ Group = $group; Account = ''; Name = '(group not found)'; Type = '' }
            continue
        }
        foreach ($m in $members) {
            [pscustomobject]@{ Group = $group; Account = $m.SamAccountName; Name = $m.Name; Type = $m.objectClass }
        }
    }
}
. (Join-Path $PSScriptRoot '..\AD\RecycleBin.ps1')

function Get-ITCoreDomainAccountEvents {
    param([ValidateRange(1, 31)][int]$Days = 7)

    if ($Global:ITCoreDemo) {
        [pscustomobject]@{
            Time = (Get-Date).AddHours(-1); Controller = 'demo-dc.example.test'; EventId = 4740
            Action = 'Account locked'; Actor = 'DEMO\DEMO-DC$'; Account = 'sam.rivera'; AccountDomain = 'DEMO'; RecordId = 1001
        }
        return
    }
    $controllers = @($Global:Config.reports.auditDomainControllers | Where-Object { $_ } | Sort-Object -Unique)
    if (-not $controllers.Count) { throw 'Configure reports.auditDomainControllers before running this report.' }

    $actions = @{
        4720 = 'Account created'; 4722 = 'Account enabled'; 4724 = 'Password reset attempted'
        4725 = 'Account disabled'; 4726 = 'Account deleted'; 4738 = 'Account changed'
        4740 = 'Account locked'; 4767 = 'Account unlocked'
    }
    $filter = @{ LogName = 'Security'; Id = [int[]]$actions.Keys; StartTime = (Get-Date).AddDays(-$Days) }
    $limit = (Get-ITCoreReportMaxRows) + 1
    $records = foreach ($controller in $controllers) {
        try {
            foreach ($record in Get-WinEvent -ComputerName $controller -FilterHashtable $filter -MaxEvents $limit -ErrorAction Stop) {
                [xml]$eventXml = $record.ToXml()
                $data = @{}
                foreach ($field in $eventXml.Event.EventData.Data) { $data[[string]$field.Name] = [string]$field.'#text' }
                $actor = [string]$data.SubjectUserName
                if ($actor -and $data.SubjectDomainName -and $data.SubjectDomainName -ne '-') { $actor = "$($data.SubjectDomainName)\$actor" }
                [pscustomobject]@{
                    Time = $record.TimeCreated; Controller = $controller; EventId = $record.Id
                    Action = $actions[[int]$record.Id]; Actor = $actor; Account = [string]$data.TargetUserName
                    AccountDomain = [string]$data.TargetDomainName; RecordId = $record.RecordId
                }
            }
        }
        catch {
            if ($_.FullyQualifiedErrorId -notmatch '^NoMatchingEventsFound(?:,|$)') {
                throw "Could not read the security log on $controller`: $($_.Exception.Message)"
            }
        }
    }
    $records | Sort-Object -Property @{ Expression = 'Time'; Descending = $true }, Controller, RecordId | Select-Object -First $limit
}

function Get-ITCoreReportCatalog {
    <#
    .SYNOPSIS
    Every report the tool offers, in the order of the Reports tab. ParamLabel is empty when the report takes no number of days.
    Kind says what the Account column holds (User or Computer), so a double-click can open the right tab.
    #>
    @(
        [pscustomobject]@{ Id = 'inactive-users'; Function = 'Get-ITCoreInactiveUsers'; Kind = 'User'
            Description = 'Enabled users who have not signed in for the given number of days. The last logon date is replicated about every 14 days, so treat it as approximate.'
            ParamLabel = 'Inactive for (days)'; Default = 90; Max = 3650 }
        [pscustomobject]@{ Id = 'expiring-passwords'; Function = 'Get-ITCoreExpiringPasswords'; Kind = 'User'
            Description = 'Enabled users whose password expires within the given number of days. Passwords that already expired appear with a negative number of days left.'
            ParamLabel = 'Expiring within (days)'; Default = 14; Max = 365 }
        [pscustomobject]@{ Id = 'locked-accounts'; Function = 'Get-ITCoreLockedUsers'; Kind = 'User'
            Description = 'Users that are locked out right now.'
            ParamLabel = ''; Default = 0; Max = 0 }
        [pscustomobject]@{ Id = 'inactive-computers'; Function = 'Get-ITCoreInactiveComputers'; Kind = 'Computer'
            Description = 'Enabled computer accounts that have not signed in to the domain for the given number of days. Good candidates to disable or delete.'
            ParamLabel = 'Inactive for (days)'; Default = 90; Max = 3650 }
        [pscustomobject]@{ Id = 'password-never-expires'; Function = 'Get-ITCorePasswordNeverExpires'; Kind = 'User'
            Description = 'Enabled users whose password is set to never expire. This is normal for service accounts and a risk for people.'
            ParamLabel = ''; Default = 0; Max = 0 }
        [pscustomobject]@{ Id = 'new-accounts'; Function = 'Get-ITCoreNewAccounts'; Kind = 'User'
            Description = 'Users created in the last days. Use it to check that every new account was requested.'
            ParamLabel = 'Created in the last (days)'; Default = 30; Max = 3650 }
        [pscustomobject]@{ Id = 'disabled-not-moved'; Function = 'Get-ITCoreDisabledNotMoved'; Kind = 'User'
            Description = 'Disabled users that are still in the employees OU. Offboarding normally moves them to the disabled OU.'
            ParamLabel = ''; Default = 0; Max = 0 }
        [pscustomobject]@{ Id = 'privileged-members'; Function = 'Get-ITCorePrivilegedMembers'; Kind = 'User'
            Description = 'Members, including nested ones, of the groups listed in access.protectedGroups. Review who has administrative rights.'
            ParamLabel = ''; Default = 0; Max = 0 }
        [pscustomobject]@{ Id = 'domain-account-activity'; Function = 'Get-ITCoreDomainAccountEvents'; Kind = 'Event'
            Description = 'Account management events from configured domain controllers. Requires access to their security logs.'
            ParamLabel = 'Activity in the last (days)'; Default = 7; Max = 31 }
        [pscustomobject]@{ Id = 'deleted-accounts'; Function = 'Get-ITCoreDeletedAccounts'; Kind = 'Deleted'
            Description = 'Recoverable users and computers from the Active Directory Recycle Bin.'
            ParamLabel = ''; Default = 0; Max = 0 }
    )
}
function Get-ITCoreReportMaxRows {
    <#
    .SYNOPSIS
    The most rows a report shows (reports.maxRows in the configuration, default 5000, never below 100 or above 100000).
    #>
    $v = 5000
    try { if ($null -ne $Global:Config.reports.maxRows) { $v = [int]$Global:Config.reports.maxRows } } catch { $v = 5000 }
    return [math]::Min([math]::Max($v, 100), 100000)
}
function Invoke-ITCoreReport {
    <#
    .SYNOPSIS
    Runs a report from the catalog. -MaxRows limits the rows (default: reports.maxRows; 0 means no limit).
    #>
    param(
        [Parameter(Mandatory)][string]$Id,
        [int]$Days = 0,
        [int]$MaxRows = -1
    )
    $def = Get-ITCoreReportCatalog | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $def) { throw "Unknown report '$Id'." }
    $splat = @{}
    if ($def.ParamLabel) { $splat['Days'] = $Days }
    $rows = @(& $def.Function @splat)
    $cap = if ($MaxRows -lt 0) { Get-ITCoreReportMaxRows } else { $MaxRows }
    if ($def.Kind -in 'Event', 'Deleted') {
        $eventCap = Get-ITCoreReportMaxRows
        if ($cap -eq 0 -or $cap -gt $eventCap) { $cap = $eventCap }
    }
    if ($cap -gt 0 -and $rows.Count -gt $cap) { $rows = @($rows | Select-Object -First $cap) }
    return $rows
}function Select-ITCoreReportRows {
    <#
    .SYNOPSIS
    Rows where any column contains -Filter (case-insensitive, plain text, no wildcards). An empty filter returns every row.
    #>
    param(
        [AllowEmptyCollection()][object[]]$Data = @(),
        [string]$Filter = ''
    )
    $rows = @($Data | Where-Object { $_ })
    $q = $Filter.Trim()
    if (-not $q) { return $rows }
    @($rows | Where-Object {
        $hit = $false
        foreach ($p in $_.PSObject.Properties) {
            if (([string]$p.Value).IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $hit = $true; break }
        }
        $hit
    })
}
