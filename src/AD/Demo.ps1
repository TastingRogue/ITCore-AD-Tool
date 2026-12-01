# Offline directory for the demo session. Filters are limited to the queries ITCore issues.
function New-ITCoreDemoConfig {
    $base = 'DC=demo,DC=example,DC=test'
    [pscustomobject]@{
        organization = [pscustomobject]@{ toolTitle = 'ITCore AD Tool'; trayText = 'ITCore Demo'; author = 'ITCore'; theme = 'light'; language = 'auto' }
        domain = [pscustomobject]@{ dnsName = 'demo.example.test'; baseDn = $base; emailDomain = 'demo.example.test' }
        access = [pscustomobject]@{ protectedGroups = @('Demo Administrators') }
        ou = [pscustomobject]@{
            employees = "OU=Employees,$base"; disabledEmployees = "OU=Disabled Employees,$base"
            computers = "OU=Computers,$base"; disabledComputers = "OU=Disabled Computers,$base"
        }
        onboarding = [pscustomobject]@{
            enabled = $true; groupContainer = "CN=Users,$base"; initialPasswordLength = 14
            companies = @([pscustomobject]@{ name = 'Demo Support'; office = 'US-Demo' })
            countries = @([pscustomobject]@{ name = 'United States'; code = 'US'; officePrefix = 'US'; groupName = 'US-Employees'; addressFields = $false; companies = @('Demo Support') })
            departments = @([pscustomobject]@{ code = 'IT'; titles = @('IT Support Specialist'); managers = @('Maria Santos') })
        }
        offboarding = [pscustomobject]@{ groupRemovalPattern = '*Employees*' }
        safety = [pscustomobject]@{ dryRun = $true }
        integrations = [pscustomobject]@{}
        updates = [pscustomobject]@{}
    }
}

function New-ITCoreDemoDirectory {
    $today = (Get-Date).Date
    $users = foreach ($entry in @(
        @{ Name = 'Maria Santos'; Sam = 'maria.santos'; Enabled = $true; Locked = $false; Last = 1; Age = 20 }
        @{ Name = 'Sam Rivera'; Sam = 'sam.rivera'; Enabled = $true; Locked = $true; Last = 125; Age = 300 }
        @{ Name = 'Jordan Lee'; Sam = 'jordan.lee'; Enabled = $false; Locked = $false; Last = 60; Age = 450 }
        @{ Name = 'Demo Operator'; Sam = 'demo.ops'; Enabled = $true; Locked = $false; Last = 2; Age = 365 }
    )) {
        $mail = "$($entry.Sam)@$($Global:Config.domain.emailDomain)"
        $group = "CN=US-Employees,$($Global:Config.onboarding.groupContainer)"
        $never = $entry.Sam -eq 'demo.ops'
        [pscustomobject]@{
            Name = $entry.Name; DisplayName = $entry.Name; SamAccountName = $entry.Sam; UserPrincipalName = $mail; Mail = $mail
            DistinguishedName = "CN=$($entry.Name),$($Global:Config.ou.employees)"; Department = 'IT'; Enabled = $entry.Enabled
            LockedOut = $entry.Locked; PasswordNeverExpires = $never; PasswordExpired = $false; CannotChangePassword = $false
            LastLogonDate = $today.AddDays(-$entry.Last); whenCreated = $today.AddDays(-$entry.Age); whenChanged = $today.AddDays(-1)
            PasswordLastSet = $today.AddDays(-20); 'msDS-UserPasswordExpiryTimeComputed' = if ($never) { [long]::MaxValue } else { $today.AddDays(7).ToFileTime() }
            Office = 'US-Demo'; physicalDeliveryOfficeName = 'US-Demo'; Company = 'Demo Support'; memberOf = @($group); proxyAddresses = @("SMTP:$mail")
        }
    }
    $computers = foreach ($entry in @(
        @{ Name = 'DEMO-PC01'; Manager = 'maria.santos'; Last = 1; Enabled = $true; Online = $true }
        @{ Name = 'DEMO-PC02'; Manager = 'sam.rivera'; Last = 150; Enabled = $true; Online = $false }
        @{ Name = 'DEMO-LAB01'; Manager = 'jordan.lee'; Last = 90; Enabled = $false; Online = $false }
    )) {
        [pscustomobject]@{
            Name = $entry.Name; SamAccountName = "$($entry.Name)`$"; DNSHostName = "$($entry.Name).$($Global:Config.domain.dnsName)"
            DistinguishedName = "CN=$($entry.Name),$($Global:Config.ou.computers)"; ManagedBy = $entry.Manager
            LastLogonDate = $today.AddDays(-$entry.Last); whenCreated = $today.AddDays(-200); whenChanged = $today.AddDays(-1)
            Enabled = $entry.Enabled; Online = $entry.Online; LockedOut = $false; PasswordExpired = $false; OperatingSystem = 'Windows 11'
        }
    }
    [pscustomobject]@{ Users = @($users); Computers = @($computers) }
}

function Select-ITCoreDemoRecords {
    param([object[]]$Records, [string]$Query, [string]$RecordIdentity, [int]$Limit)

    if ($RecordIdentity) {
        $Records = @($Records | Where-Object { $RecordIdentity -in $_.SamAccountName, $_.Name, $_.DistinguishedName })
    }
    else {
        # AD resolves variables from its caller's scope. Mirror the same lookup for ITCore's known queries.
        $inputValues = @{}
        foreach ($variable in 'pattern', 'LogonAccount', 'OffboardingAccount', 'Computer', 'Sam', 'name', 'mail', 'upn', 'proxy', 'since', 'managerName') {
            $inputValues[$variable] = (Get-Variable -Name $variable -Scope 2 -ErrorAction SilentlyContinue).Value
        }
        $Records = @(switch -Regex ($Query.Trim()) {
            '^$|^\*$' { $Records; break }
            'mail -eq \$Mail' { $Records | Where-Object { $_.Mail -eq $inputValues.mail -or $_.UserPrincipalName -eq $inputValues.upn -or @($_.proxyAddresses -like $inputValues.proxy).Count }; break }
            '\$pattern' { $Records | Where-Object { @($_.Name, $_.SamAccountName, $_.Mail, $_.UserPrincipalName, $_.DNSHostName) -like $inputValues.pattern }; break }
            'SamAccountName -eq \$Sam' { $Records | Where-Object SamAccountName -eq $inputValues.Sam; break }
            'SamAccountName -like \$(LogonAccount|OffboardingAccount)' { $Records | Where-Object SamAccountName -like $inputValues[$Matches[1]]; break }
            'Name -like \$Computer' { $Records | Where-Object Name -like $inputValues.Computer; break }
            'DisplayName -eq \$managerName' { $Records | Where-Object DisplayName -eq $inputValues.managerName; break }
            'Name -eq \$name' { $Records | Where-Object Name -eq $inputValues.name; break }
            'ManagedBy -eq \$Sam' { $Records | Where-Object ManagedBy -eq $inputValues.Sam; break }
            'Enabled -eq \$true -and PasswordNeverExpires -eq (\$true|\$false)' {
                $never = $Matches[1] -eq '$true'
                $Records | Where-Object { $_.Enabled -and $_.PasswordNeverExpires -eq $never }; break
            }
            'Enabled -eq \$true' { $Records | Where-Object Enabled; break }
            'Enabled -eq \$false' { $Records | Where-Object { $_.Enabled -eq $false }; break }
            'whenCreated -ge \$since' { $Records | Where-Object whenCreated -ge $inputValues.since; break }
            default { throw "Unsupported demo directory query: $Query" }
        })
    }
    if ($Limit -gt 0) { $Records | Select-Object -First $Limit } else { $Records }
}

function Get-ADUser {
    [CmdletBinding()]
    param($Filter, $Identity, $Properties, $SearchBase, [int]$ResultSetSize, $Credential)
    Select-ITCoreDemoRecords -Records $Global:ITCoreDemoDirectory.Users -Query ([string]$Filter) -RecordIdentity $Identity -Limit $ResultSetSize
}
function Get-ADComputer {
    [CmdletBinding()]
    param($Filter, $Identity, $Properties, $SearchBase, [int]$ResultSetSize, $Credential)
    Select-ITCoreDemoRecords -Records $Global:ITCoreDemoDirectory.Computers -Query ([string]$Filter) -RecordIdentity $Identity -Limit $ResultSetSize
}
function Get-ADObject {
    [CmdletBinding()]
    param($Identity, $Filter, $SearchBase, $SearchScope, [int]$ResultSetSize, $Credential)
    if ($Identity -eq $Global:Config.ou.employees) { return [pscustomobject]@{ DistinguishedName = $Identity } }
    Select-ITCoreDemoRecords -Records $Global:ITCoreDemoDirectory.Users -Query ([string]$Filter) -RecordIdentity $Identity -Limit $ResultSetSize
}
function Get-ADGroup {
    [CmdletBinding()]
    param($Identity, $Credential)
    if ($Identity -eq "CN=US-Employees,$($Global:Config.onboarding.groupContainer)") { [pscustomobject]@{ DistinguishedName = $Identity } }
}
function Get-ADGroupMember {
    [CmdletBinding()]
    param($Identity, [switch]$Recursive)
    if ($Identity -eq 'Demo Administrators') { [pscustomobject]@{ Name = 'Demo Operator'; SamAccountName = 'demo.ops'; objectClass = 'user' } }
}
function Get-ADPrincipalGroupMembership {
    [CmdletBinding()]
    param($Identity)
    if ($Identity -eq 'demo.ops' -or $Identity -like 'CN=Demo Operator,*') { [pscustomobject]@{ Name = 'Demo Administrators' } }
    [pscustomobject]@{ Name = $(if ($Identity -like 'DEMO-PC*' -or $Identity -like 'CN=DEMO-*,*') { 'Demo Computers' } else { 'US-Employees' }) }
}
function Search-ADAccount {
    [CmdletBinding()]
    param([switch]$LockedOut, [switch]$UsersOnly, $SearchBase)
    $Global:ITCoreDemoDirectory.Users | Where-Object LockedOut
}

# Shadow directory writes in both the main session and workers, even if the AD module was preloaded.
foreach ($command in 'Add-ADGroupMember', 'Disable-ADAccount', 'Enable-ADAccount', 'Move-ADObject', 'New-ADUser', 'Remove-ADComputer', 'Remove-ADGroupMember', 'Remove-ADUser', 'Set-ADAccountPassword', 'Set-ADUser', 'Unlock-ADAccount') {
    Set-Item -Path "function:$command" -Value { throw 'Directory writes are disabled in demo mode.' }
}
