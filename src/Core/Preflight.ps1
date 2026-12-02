# ITCore - checks the configuration against the real directory before the first use (read-only: it never changes anything).
# Needs Config.ps1 loaded. The ActiveDirectory module is needed for the directory checks.
function Get-ITCoreRequiredSecrets {
    <#
    .SYNOPSIS
    The secrets (API keys, tokens, passwords) the enabled integrations need: Name is the file name in infos\secrets.
    #>
    param([Parameter(Mandatory)]$Config)
    $i = $Config.integrations
    $list = New-Object System.Collections.Generic.List[object]
    if ($null -eq $i) { return $list.ToArray() }
    if ($i.firewalls.enabled -eq $true) {
        foreach ($h in @($i.firewalls.hosts) | Where-Object { $_ -and $_.enabled -ne $false }) { $list.Add([pscustomobject]@{ Name = [string]$h.secret; Description = "API key for firewall '$($h.name)'" }) }
    }
    if ($i.redmine.enabled -eq $true) { $list.Add([pscustomobject]@{ Name = [string]$i.redmine.secret; Description = 'Redmine API key' }) }
    foreach ($ci in @($i.custom) | Where-Object { $_ -and $_.enabled -eq $true }) {
        foreach ($h in $ci.headers.PSObject.Properties) {
            if ($h.Value -isnot [string] -and $h.Value.secret) { $list.Add([pscustomobject]@{ Name = [string]$h.Value.secret; Description = "Secret for $($ci.label) ($($h.Name))" }) }
        }
    }
    if ($i.slack.enabled -eq $true) {
        if ($i.slack.mode -eq 'scim') { $list.Add([pscustomobject]@{ Name = [string]$i.slack.secret; Description = 'Slack SCIM admin token (xoxp-...)' }) }
        else { $list.Add([pscustomobject]@{ Name = [string]$i.slack.secret; Description = "Slack admin password for '$($i.slack.adminUser)'" }) }
    }
    return $list.ToArray()
}
function Test-ITCoreSetup {
    <#
    .SYNOPSIS
    Checks the configuration against the directory and returns one result per check (Status: Pass, Fail, Warn or Info).
    .DESCRIPTION
    Fail means something the program needs is wrong (an OU that does not exist, a missing group). Warn is worth a look. Each check runs
    on its own: a failing one never hides the others. Only read commands are used.
    #>
    param([Parameter(Mandatory)]$Config)
    $results = New-Object System.Collections.Generic.List[object]
    $add = {
        param([string]$Group, [string]$Name, [string]$Status, [string]$Detail = '', [string]$Fix = '')
        $results.Add([pscustomobject]@{ Group = $Group; Name = $Name; Status = $Status; Detail = $Detail; Fix = $Fix })
    }
    $exists = {
        param([string]$dn)
        try { return [bool](Get-ADObject -Identity $dn -ErrorAction Stop) } catch { return $false }
    }
    $groupExists = {
        param([string]$name)
        try { return [bool](@(Get-ADGroup -Filter { Name -eq $name } -ErrorAction Stop | Where-Object { $_ }).Count) } catch { return $false }
    }
    # --- directory
    $hasAd = [bool](Get-Module -ListAvailable -Name ActiveDirectory -ErrorAction SilentlyContinue)
    if (-not $hasAd) {
        & $add 'Directory' 'ActiveDirectory module (RSAT)' 'Fail' 'Not installed' 'Install RSAT: Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0 (as administrator)'
    }
    else {
        & $add 'Directory' 'ActiveDirectory module (RSAT)' 'Pass' 'Installed'
        $domain = $null
        try { $domain = Get-ADDomain -ErrorAction Stop } catch { }
        if (-not $domain) { & $add 'Directory' 'Domain reachable' 'Fail' 'This computer cannot reach a domain controller' 'Run it from a computer joined to the domain, with network access to a domain controller.' }
        else {
            & $add 'Directory' 'Domain reachable' 'Pass' ([string]$domain.DNSRoot)
            if ([string]$domain.DNSRoot -ine [string]$Config.domain.dnsName) {
                & $add 'Directory' 'Domain name in the configuration' 'Warn' "The configuration says '$($Config.domain.dnsName)' but this computer is in '$($domain.DNSRoot)'" 'Fix domain.dnsName and domain.baseDn in config\itcore.config.json.'
            }
            else { & $add 'Directory' 'Domain name in the configuration' 'Pass' ([string]$Config.domain.dnsName) }
            foreach ($key in 'employees', 'disabledEmployees', 'computers', 'disabledComputers') {
                $dn = [string]$Config.ou.$key
                if (& $exists $dn) { & $add 'Organizational units' "ou.$key" 'Pass' $dn }
                else { & $add 'Organizational units' "ou.$key" 'Fail' "Not found: $dn" "Create it in Active Directory or correct ou.$key in the configuration." }
            }
            foreach ($g in @($Config.access.adminGroup) + @($Config.access.protectedGroups) + @($Config.access.readOnlyGroup) | Where-Object { $_ } | Select-Object -Unique) {
                if (& $groupExists ([string]$g)) { & $add 'Groups' "Group '$g'" 'Pass' }
                else { & $add 'Groups' "Group '$g'" 'Fail' 'Not found in Active Directory' 'Create the group or correct the name in access.* of the configuration.' }
            }
            $directoryServer = [string]$Config.domain.dnsName
            $delegated = $Config.access.delegated
            if ($delegated.group) {
                $name = "Delegated support group '$($delegated.group)'"
                try {
                    if (-not (Get-ADGroup -Identity $delegated.group -Server $directoryServer -ErrorAction Stop)) { throw 'The group was not found.' }
                    & $add 'Delegation' $name 'Pass'
                }
                catch { & $add 'Delegation' $name 'Fail' $_.Exception.Message 'Check access.delegated.group and the Windows account rights.' }
                foreach ($ou in @($delegated.rules.ou | Where-Object { $_ } | Sort-Object -Unique)) {
                    try {
                        if (-not (Get-ADOrganizationalUnit -Identity $ou -Server $directoryServer -ErrorAction Stop)) { throw 'The OU was not found.' }
                        & $add 'Delegation' $ou 'Pass'
                    }
                    catch { & $add 'Delegation' $ou 'Fail' $_.Exception.Message 'Check the OU distinguished name in access.delegated.rules.' }
                }
            }
            if ($Config.access.recycleBinEnabled -eq $true) {
                try {
                    $feature = Get-ADOptionalFeature -Identity 'Recycle Bin Feature' -Server $directoryServer -ErrorAction Stop
                    if (-not @($feature.EnabledScopes | Where-Object { $_ }).Count) { throw 'The feature is disabled in the forest.' }
                    & $add 'Recovery' 'Active Directory Recycle Bin' 'Pass' 'Enabled in the forest'
                }
                catch { & $add 'Recovery' 'Active Directory Recycle Bin' 'Fail' $_.Exception.Message 'Confirm the Recycle Bin is enabled and that this Windows account can query the forest configuration.' }
            }
            $ob = $Config.onboarding
            if ($ob.enabled -eq $true) {
                $container = [string]$ob.groupContainer
                $containerOk = & $exists $container
                if ($containerOk) { & $add 'Onboarding' 'onboarding.groupContainer' 'Pass' $container }
                else { & $add 'Onboarding' 'onboarding.groupContainer' 'Fail' "Not found: $container" 'Correct onboarding.groupContainer (Onboarding lists tab, General).' }
                foreach ($c in @($ob.countries)) {
                    $dn = "CN=$($c.groupName),$container"
                    if (-not $containerOk) { continue }
                    if (& $exists $dn) { & $add 'Onboarding' "Group of $($c.name)" 'Pass' ([string]$c.groupName) }
                    else { & $add 'Onboarding' "Group of $($c.name)" 'Fail' "Not found: $dn" 'Create the group or correct the group name in the Onboarding lists tab.' }
                }
                foreach ($d in @($ob.departments)) {
                    foreach ($m in @($d.managers)) {
                        $mgr = [string]$m
                        $found = $false
                        try { $found = [bool](@(Get-ADUser -Filter { Name -eq $mgr } -ErrorAction Stop | Where-Object { $_ }).Count) } catch { }
                        if ($found) { & $add 'Onboarding' "Manager $mgr ($($d.code))" 'Pass' }
                        else { & $add 'Onboarding' "Manager $mgr ($($d.code))" 'Warn' 'No user with this display name' 'Correct the name in the Onboarding lists tab (Departments).' }
                    }
                }
            }
        }
    }
    # Query at most one event per controller using the same Windows identity as the report.
    foreach ($controller in @($Config.reports.auditDomainControllers | Where-Object { $_ } | Sort-Object -Unique)) {
        $name = "Security log on $controller"
        try {
            Get-WinEvent -ComputerName $controller -FilterHashtable @{ LogName = 'Security'; StartTime = (Get-Date).AddDays(-1) } -MaxEvents 1 -ErrorAction Stop | Out-Null
            & $add 'Domain audit' $name 'Pass'
        }
        catch {
            if ($_.FullyQualifiedErrorId -match '^NoMatchingEventsFound(?:,|$)') { & $add 'Domain audit' $name 'Pass' 'No events in the last day' }
            else { & $add 'Domain audit' $name 'Fail' $_.Exception.Message 'Check the Windows account permission to read the Security log and RPC connectivity.' }
        }
    }
    if ($Config.integrations.office365.enabled -eq $true -and $Config.integrations.office365.offboardingMailbox.enabled -eq $true) {
        $exchange = Get-Module -ListAvailable -Name ExchangeOnlineManagement | Where-Object Version -ge ([version]'3.0') | Sort-Object Version -Descending | Select-Object -First 1
        if ($exchange) { & $add 'Integrations' 'Exchange Online PowerShell' 'Pass' ([string]$exchange.Version) }
        else { & $add 'Integrations' 'Exchange Online PowerShell' 'Fail' 'ExchangeOnlineManagement 3.0 or later is required' 'Run Install-Module ExchangeOnlineManagement -Scope CurrentUser.' }
    }
    # --- secrets of the enabled integrations
    foreach ($s in @(Get-ITCoreRequiredSecrets -Config $Config)) {
        $has = $false
        try { $has = [bool](Get-ITCoreSecret -Name $s.Name) } catch { }
        if ($has) { & $add 'Integrations' $s.Description 'Pass' "secret '$($s.Name)' stored" }
        else { & $add 'Integrations' $s.Description 'Fail' "secret '$($s.Name)' is missing" 'Run .\Setup-ITCore.ps1 -UpdateSecrets as the user who will use ITCore.' }
    }
    # --- mode
    if ($Config.safety.dryRun -eq $true) { & $add 'Mode' 'Dry-run' 'Info' 'ON: nothing is changed in Active Directory. Set safety.dryRun to false when the tests look right.' }
    else { & $add 'Mode' 'Dry-run' 'Info' 'OFF: actions change Active Directory.' }
    return $results.ToArray()
}
function Format-ITCoreSetupReport {
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Results)
    $lines = New-Object System.Collections.Generic.List[string]
    $group = ''
    foreach ($r in $Results) {
        if ($r.Group -ne $group) { $group = $r.Group; $lines.Add(''); $lines.Add($group) }
        $tag = switch ($r.Status) { 'Pass' { '[ OK ]' } 'Fail' { '[FAIL]' } 'Warn' { '[WARN]' } default { '[INFO]' } }
        $text = "  $tag $($r.Name)"
        if ($r.Detail) { $text += ' - ' + $r.Detail }
        $lines.Add($text)
        if ($r.Fix -and $r.Status -in 'Fail', 'Warn') { $lines.Add("         -> $($r.Fix)") }
    }
    $fails = @($Results | Where-Object { $_.Status -eq 'Fail' }).Count
    $warns = @($Results | Where-Object { $_.Status -eq 'Warn' }).Count
    $lines.Add('')
    $lines.Add("Result: $fails failed, $warns warning(s), $(@($Results | Where-Object { $_.Status -eq 'Pass' }).Count) passed.")
    return ($lines -join [Environment]::NewLine).TrimStart()
}
