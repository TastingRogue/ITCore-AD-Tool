# ITCore - configuration and secret helpers.
# Dot-source this file: . .\src\Core\Config.ps1
# Requires $Global:ITCoreRoot to be set by the caller.

function Get-ITCoreConfigPath {
    if ($env:ITCORE_CONFIG) { return $env:ITCORE_CONFIG }
    return (Join-Path $Global:ITCoreRoot 'config\itcore.config.json')
}

function Test-ITCoreConfig {
    <#
    .SYNOPSIS
    Returns a list of problems found in a configuration object. An empty list means valid.
    #>
    param([Parameter(Mandatory)] $Config)

    $problems = New-Object System.Collections.Generic.List[string]
    $require = {
        param([string]$Label, $Value)
        if ([string]::IsNullOrWhiteSpace([string]$Value)) { $problems.Add("Missing value: $Label") }
    }

    & $require 'domain.baseDn'     $Config.domain.baseDn
    & $require 'domain.emailDomain' $Config.domain.emailDomain
    & $require 'access.adminGroup' $Config.access.adminGroup
    & $require 'ou.employees'          $Config.ou.employees
    & $require 'ou.disabledEmployees'  $Config.ou.disabledEmployees
    & $require 'ou.computers'          $Config.ou.computers
    & $require 'ou.disabledComputers'  $Config.ou.disabledComputers

    if ($Config.organization.theme -and @('light', 'dark') -notcontains $Config.organization.theme) {
        $problems.Add("organization.theme must be 'light' or 'dark' (found '$($Config.organization.theme)')")
    }

    if ($Config.organization.language -and [string]$Config.organization.language -notmatch '^(auto|[a-z]{2,3})$') {
        $problems.Add("organization.language must be 'auto' or a language code such as 'en' or 'es' (found '$($Config.organization.language)')")
    }
    if ($Config.domain.baseDn -match 'contoso') {
        $problems.Add('The configuration still contains the example values (contoso). Run Setup-ITCore.ps1 or edit the file.')
    }

    foreach ($ouName in 'employees', 'disabledEmployees', 'computers', 'disabledComputers') {
        $dn = [string]$Config.ou.$ouName
        if ($dn -and $Config.domain.baseDn -and -not $dn.EndsWith([string]$Config.domain.baseDn, [StringComparison]::OrdinalIgnoreCase)) {
            $problems.Add("ou.$ouName is not inside domain.baseDn: $dn")
        }
    }

    $integ = $Config.integrations
    if ($integ.firewalls.enabled -eq $true) {
        & $require 'integrations.firewalls.urlFormat' $integ.firewalls.urlFormat
        if (-not @($integ.firewalls.hosts).Count) { $problems.Add('integrations.firewalls.hosts is empty') }
        foreach ($h in @($integ.firewalls.hosts)) {
            & $require 'integrations.firewalls.hosts[].name'   $h.name
            & $require 'integrations.firewalls.hosts[].secret' $h.secret
        }
    }
    if ($integ.redmine.enabled -eq $true) {
        & $require 'integrations.redmine.baseUrl' $integ.redmine.baseUrl
        & $require 'integrations.redmine.secret'  $integ.redmine.secret
    }
    if ($integ.slack.enabled -eq $true) {
        $mode = if ($integ.slack.mode) { [string]$integ.slack.mode } else { 'robot' }
        if (@('scim', 'robot') -notcontains $mode) { $problems.Add("integrations.slack.mode must be 'scim' or 'robot' (found '$mode')") }
        & $require 'integrations.slack.secret' $integ.slack.secret
        if ($mode -eq 'robot') {
            & $require 'integrations.slack.robotPath' $integ.slack.robotPath
            & $require 'integrations.slack.adminUser' $integ.slack.adminUser
        }
    }
    if (Get-Command Test-ITCoreCustomIntegration -ErrorAction SilentlyContinue) {
        $seenIds = @{}
        foreach ($ci in @($integ.custom)) {
            if ($null -eq $ci -or $ci.enabled -ne $true) { continue }
            foreach ($issue in (Test-ITCoreCustomIntegration -Definition $ci)) { $problems.Add($issue) }
            $cid = [string]$ci.id
            if ($cid) { if ($seenIds.ContainsKey($cid)) { $problems.Add("integrations.custom has two enabled entries with id '$cid'") } else { $seenIds[$cid] = $true } }
        }
    }
    if ($null -ne $Config.reports -and $null -ne $Config.reports.maxRows) {
        $n = 0
        if (-not [int]::TryParse([string]$Config.reports.maxRows, [ref]$n) -or $n -lt 100 -or $n -gt 100000) { $problems.Add('reports.maxRows must be a number between 100 and 100000') }
    }
    if ($null -ne $Config.access.delegated) {
        $policy = $Config.access.delegated
        & $require 'access.delegated.group' $policy.group
        if ($policy.rules -isnot [array] -or $policy.rules.Count -eq 0) {
            $problems.Add('access.delegated.rules must contain at least one rule')
        }
        foreach ($rule in @($policy.rules | Where-Object { $_ })) {
            & $require 'access.delegated.rules[].ou' $rule.ou
            if ([string]$rule.ou -notmatch '^OU=' -or -not ([string]$rule.ou).EndsWith("," + [string]$Config.domain.baseDn, [StringComparison]::OrdinalIgnoreCase)) {
                $problems.Add('access.delegated.rules[].ou must be an OU in the configured domain')
            }
            if ($rule.actions -isnot [array] -or $rule.actions.Count -eq 0 -or @($rule.actions | Where-Object { $_ -notin 'UnlockUser', 'ResetPassword' }).Count) {
                $problems.Add('access.delegated.rules[].actions must list UnlockUser, ResetPassword or both')
            }
        }
    }
    if ($null -ne $Config.access.recycleBinEnabled -and $Config.access.recycleBinEnabled -isnot [bool]) {
        $problems.Add('access.recycleBinEnabled must be true or false')
    }
    $mailbox = $Config.integrations.office365.offboardingMailbox
    if ($mailbox.enabled -eq $true) {
        $tenant = [guid]::Empty
        if ($Config.integrations.office365.enabled -ne $true) { $problems.Add('Enable office365 before enabling offboardingMailbox') }
        if (-not [guid]::TryParse([string]$mailbox.tenantId, [ref]$tenant) -or $tenant -eq [guid]::Empty) {
            $problems.Add('integrations.office365.offboardingMailbox.tenantId must be a tenant GUID')
        }
        if ([string]$mailbox.operatorUpn -notmatch '^[^\s@*?]+@[^\s@*?]+$') {
            $problems.Add('integrations.office365.offboardingMailbox.operatorUpn must be a full sign-in name')
        }
        if ($null -ne $mailbox.internalReply -and $mailbox.internalReply -isnot [string]) {
            $problems.Add('integrations.office365.offboardingMailbox.internalReply must be text')
        }
    }
    if ($null -ne $Config.reports.auditDomainControllers) {
        $controllers = $Config.reports.auditDomainControllers
        if ($controllers -isnot [array] -or $controllers.Count -gt 16) {
            $problems.Add('reports.auditDomainControllers must be an array of up to 16 controller names')
        }
        elseif (@($controllers | Where-Object { $_ -isnot [string] -or $_ -notmatch '^(?=.{1,253}$)[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)*$' }).Count) {
            $problems.Add('reports.auditDomainControllers contains an invalid host name')
        }
    }
    if ($Config.updates.versionUrl -and [string]$Config.updates.versionUrl -notmatch '^(https://|\\\\|[A-Za-z]:\\)') {
        $problems.Add('updates.versionUrl must be an https URL, a UNC path or a local path')
    }

    if ($Config.onboarding.enabled -eq $true) {
        $ob = $Config.onboarding
        if (-not @($ob.countries).Count)   { $problems.Add('onboarding.countries is empty') }
        if (-not @($ob.companies).Count)   { $problems.Add('onboarding.companies is empty') }
        if (-not @($ob.departments).Count) { $problems.Add('onboarding.departments is empty') }
        & $require 'onboarding.groupContainer' $ob.groupContainer
        if (Get-Command Test-ITCoreNamingConfig -ErrorAction SilentlyContinue) { foreach ($issue in (Test-ITCoreNamingConfig -Naming $ob.naming)) { $problems.Add($issue) } }

        $companyNames = @($ob.companies | ForEach-Object { $_.name })
        foreach ($c in @($ob.countries)) {
            & $require 'onboarding.countries[].name'        $c.name
            & $require 'onboarding.countries[].code'        $c.code
            & $require 'onboarding.countries[].officePrefix' $c.officePrefix
            & $require 'onboarding.countries[].groupName'   $c.groupName
            foreach ($cn in @($c.companies)) {
                if ($companyNames -notcontains $cn) { $problems.Add("Country '$($c.name)' references unknown company '$cn'") }
            }
        }
        foreach ($co in @($ob.companies)) {
            if (-not $co.remote -and [string]::IsNullOrWhiteSpace([string]$co.office)) {
                $problems.Add("Company '$($co.name)' needs an 'office' or 'remote': true")
            }
        }
        foreach ($d in @($ob.departments)) {
            & $require 'onboarding.departments[].code' $d.code
            if (-not @($d.titles).Count)   { $problems.Add("Department '$($d.code)' has no titles") }
            if (-not @($d.managers).Count) { $problems.Add("Department '$($d.code)' has no managers") }
        }
    }

    return , $problems.ToArray()
}

function Import-ITCoreConfig {
    <#
    .SYNOPSIS
    Reads and validates the JSON configuration. Throws with a readable message on failure.
    #>
    param([string]$Path = (Get-ITCoreConfigPath))

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Configuration file not found:`n$Path`n`nRun Setup-ITCore.ps1 to create it, or copy config\itcore.config.example.json to config\itcore.config.json and edit it."
    }

    try {
        $config = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    catch {
        throw "The configuration file is not valid JSON:`n$Path`n`n$($_.Exception.Message)"
    }

    # Optional sections default to disabled.
    if ($null -eq $config.integrations) { $config | Add-Member -NotePropertyName integrations -NotePropertyValue ([pscustomobject]@{}) }
    if ($null -eq $config.onboarding)   { $config | Add-Member -NotePropertyName onboarding   -NotePropertyValue ([pscustomobject]@{ enabled = $false }) }
    if ($null -eq $config.organization) { $config | Add-Member -NotePropertyName organization -NotePropertyValue ([pscustomobject]@{}) }
    if ($null -eq $config.access.protectedGroups) {
        $config.access | Add-Member -NotePropertyName protectedGroups -NotePropertyValue @('Domain Admins') -Force
    }
    if ($null -eq $config.offboarding) {
        $config | Add-Member -NotePropertyName offboarding -NotePropertyValue ([pscustomobject]@{ groupRemovalPattern = '*Employees*' })
    }

    $problems = Test-ITCoreConfig -Config $config
    if ($problems.Count -gt 0) {
        throw "The configuration has problems:`n$Path`n`n- " + ($problems -join "`n- ")
    }

    # Resolve the Slack robot path relative to the tool folder.
    $slack = $config.integrations.slack
    if ($slack -and $slack.robotPath -and -not [System.IO.Path]::IsPathRooted([string]$slack.robotPath)) {
        $slack.robotPath = Join-Path $Global:ITCoreRoot ([string]$slack.robotPath)
    }

    return $config
}

function Test-ITCoreIntegration {
    param([Parameter(Mandatory)][string]$Name)
    return ($Global:Config.integrations.$Name.enabled -eq $true)
}

# --- Secrets: stored per Windows user with DPAPI (no fixed key) -------------------------

function Get-ITCoreSecretPath {
    param([Parameter(Mandatory)][string]$Name)
    if ($Name -notmatch '^[A-Za-z0-9._-]+$') { throw "Invalid secret name '$Name'. Use letters, digits, '.', '_' or '-'." }
    return (Join-Path (Join-Path $Global:ITCoreRoot 'infos\secrets') "$Name.secret")
}

function Set-ITCoreSecret {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][SecureString]$Value
    )
    $path = Get-ITCoreSecretPath -Name $Name
    $dir = Split-Path $path -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $Value | ConvertFrom-SecureString | Set-Content -LiteralPath $path -Encoding Ascii
}

function Get-ITCoreSecret {
    <#
    .SYNOPSIS
    Returns a stored secret as SecureString (or plain text with -AsPlainText). $null if missing or unreadable.
    #>
    param(
        [Parameter(Mandatory)][string]$Name,
        [switch]$AsPlainText
    )
    $path = Get-ITCoreSecretPath -Name $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try { $secure = (Get-Content -LiteralPath $path -Raw).Trim() | ConvertTo-SecureString }
    catch { return $null }

    if (-not $AsPlainText) { return $secure }
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

