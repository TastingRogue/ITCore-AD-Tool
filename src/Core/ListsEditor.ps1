# ITCore - edits the onboarding lists (countries, companies, departments with managers and titles, e-mail formats) from the program.
# Nothing here touches Active Directory. Every change is made on a copy of the configuration, checked with the same rules as
# Import-ITCoreConfig, backed up, and only then written to config\itcore.config.json.
$Global:ITCoreListKeys = @{ countries = 'name'; companies = 'name'; departments = 'code' }
function Read-ITCoreConfigFile {
    <#
    .SYNOPSIS
    The configuration file as plain objects, exactly as written (unlike Import-ITCoreConfig, nothing is resolved or defaulted).
    #>
    $path = Get-ITCoreConfigPath
    if (-not (Test-Path -LiteralPath $path)) { throw "Configuration file not found: $path" }
    return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json)
}
function Copy-ITCoreConfigObject {
    param([Parameter(Mandatory)]$Config)
    return ($Config | ConvertTo-Json -Depth 20 | ConvertFrom-Json)
}
function ConvertTo-ITCoreStringList {
    # Trimmed, non-empty, without repeated values (case-insensitive), in the original order.
    param($Value)
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($v in @($Value)) {
        $s = ([string]$v).Trim()
        if ($s -and $seen.Add($s)) { $out.Add($s) }
    }
    return , $out.ToArray()
}
function Get-ITCoreOnboardingSection {
    param([Parameter(Mandatory)]$Config)
    if ($null -eq $Config.onboarding) { $Config | Add-Member -NotePropertyName onboarding -NotePropertyValue ([pscustomobject]@{ enabled = $false }) }
    $ob = $Config.onboarding
    foreach ($l in 'countries', 'companies', 'departments') {
        if ($null -eq $ob.$l) { $ob | Add-Member -NotePropertyName $l -NotePropertyValue @() -Force }
    }
    return $ob
}
function Get-ITCoreListItemUsage {
    <#
    .SYNOPSIS
    What depends on an item, so the screen can warn before deleting it. Only companies are referenced (by countries).
    #>
    param([Parameter(Mandatory)]$Config, [Parameter(Mandatory)][ValidateSet('countries', 'companies', 'departments')][string]$List, [Parameter(Mandatory)][string]$Key)
    $ob = Get-ITCoreOnboardingSection -Config $Config
    if ($List -ne 'companies') { return , @() }
    return , @($ob.countries | Where-Object { @($_.companies) -contains $Key } | ForEach-Object { [string]$_.name })
}
function New-ITCoreListItem {
    # Checks a form and returns the clean item that goes into the configuration. Throws a readable message for the first problem.
    param([Parameter(Mandatory)][string]$List, [Parameter(Mandatory)]$Form, [bool]$OnboardingEnabled)
    $req = {
        param([string]$value, [string]$what)
        if ([string]::IsNullOrWhiteSpace($value)) { throw "$what is required." }
        return $value.Trim()
    }
    switch ($List) {
        'companies' {
            $item = [ordered]@{ name = (& $req $Form.name 'The name') }
            if ($Form.remote -eq $true) { $item['remote'] = $true }
            else { $item['office'] = (& $req $Form.office 'The office (or tick Remote)') }
            return [pscustomobject]$item
        }
        'countries' {
            $code = & $req $Form.code 'The code'
            if ($code -notmatch '^[A-Za-z0-9]{1,5}$') { throw 'The code uses 1 to 5 letters or digits, for example US.' }
            return [pscustomobject][ordered]@{
                name = (& $req $Form.name 'The name'); code = $code
                officePrefix = (& $req $Form.officePrefix 'The office prefix'); groupName = (& $req $Form.groupName 'The group name')
                addressFields = ($Form.addressFields -ne $false); fixedState = ([string]$Form.fixedState).Trim()
                companies = (ConvertTo-ITCoreStringList $Form.companies)
            }
        }
        'departments' {
            $managers = ConvertTo-ITCoreStringList $Form.managers
            $titles = ConvertTo-ITCoreStringList $Form.titles
            if ($OnboardingEnabled -and $managers.Count -eq 0) { throw 'Add at least one manager.' }
            if ($OnboardingEnabled -and $titles.Count -eq 0) { throw 'Add at least one job title.' }
            return [pscustomobject][ordered]@{ code = (& $req $Form.code 'The code'); managers = $managers; titles = $titles }
        }
        default { throw "Unknown list '$List'." }
    }
}
function Set-ITCoreListItem {
    <#
    .SYNOPSIS
    Adds an item (-OriginalKey empty) or replaces the one whose key is -OriginalKey. Renaming a company also renames it inside the
    countries that use it. Returns the same configuration object.
    #>
    param(
        [Parameter(Mandatory)]$Config,
        [Parameter(Mandatory)][ValidateSet('countries', 'companies', 'departments')][string]$List,
        [string]$OriginalKey = '',
        [Parameter(Mandatory)]$Item
    )
    $ob = Get-ITCoreOnboardingSection -Config $Config
    $keyProp = $Global:ITCoreListKeys[$List]
    $key = [string]$Item.$keyProp
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($i in @($ob.$List)) { $items.Add($i) }
    $index = -1
    for ($n = 0; $n -lt $items.Count; $n++) { if ([string]$items[$n].$keyProp -ieq $OriginalKey -and $OriginalKey) { $index = $n; break } }
    if ($OriginalKey -and $index -lt 0) { throw "'$OriginalKey' no longer exists. Reload the list." }
    for ($n = 0; $n -lt $items.Count; $n++) {
        if ($n -ne $index -and [string]$items[$n].$keyProp -ieq $key) { throw "'$key' already exists." }
    }
    if ($List -eq 'countries') {
        $known = @($ob.companies | ForEach-Object { [string]$_.name })
        foreach ($c in @($Item.companies)) { if ($known -notcontains $c) { throw "The company '$c' does not exist." } }
    }
    if ($index -ge 0) { $items[$index] = $Item } else { $items.Add($Item) }
    $ob.$List = $items.ToArray()
    if ($List -eq 'companies' -and $OriginalKey -and ($OriginalKey -cne $key)) {
        foreach ($country in @($ob.countries)) {
            $country.companies = @(@($country.companies) | ForEach-Object { if ([string]$_ -ieq $OriginalKey) { $key } else { $_ } })
        }
    }
    return $Config
}
function Remove-ITCoreListItem {
    <#
    .SYNOPSIS
    Removes an item. Removing a company also takes it out of the countries that listed it.
    #>
    param(
        [Parameter(Mandatory)]$Config,
        [Parameter(Mandatory)][ValidateSet('countries', 'companies', 'departments')][string]$List,
        [Parameter(Mandatory)][string]$Key
    )
    $ob = Get-ITCoreOnboardingSection -Config $Config
    $keyProp = $Global:ITCoreListKeys[$List]
    $before = @($ob.$List)
    $after = @($before | Where-Object { [string]$_.$keyProp -ine $Key })
    if ($after.Count -eq $before.Count) { throw "'$Key' no longer exists. Reload the list." }
    $ob.$List = $after
    if ($List -eq 'companies') {
        foreach ($country in @($ob.countries)) { $country.companies = @(@($country.companies) | Where-Object { [string]$_ -ine $Key }) }
    }
    return $Config
}
function Set-ITCoreOnboardingGeneral {
    param(
        [Parameter(Mandatory)]$Config, [bool]$Enabled, [string]$GroupContainer = '', [string]$CompanyPhone = '', [string]$InitialPasswordPrefix = ''
    )
    $ob = Get-ITCoreOnboardingSection -Config $Config
    $ob | Add-Member -NotePropertyName enabled -NotePropertyValue $Enabled -Force
    $ob | Add-Member -NotePropertyName groupContainer -NotePropertyValue $GroupContainer.Trim() -Force
    $ob | Add-Member -NotePropertyName companyPhone -NotePropertyValue $CompanyPhone.Trim() -Force
    $ob | Add-Member -NotePropertyName initialPasswordPrefix -NotePropertyValue $InitialPasswordPrefix.Trim() -Force
    return $Config
}
function Set-ITCoreNamingLists {
    <#
    .SYNOPSIS
    Sets which e-mail formats are offered (-Options), which are the reserve (-Fallbacks) and how three-word names are read.
    Each format is an alias such as first.last or a pattern such as {f}{last}.
    #>
    param(
        [Parameter(Mandatory)]$Config, [Parameter(Mandatory)][string[]]$Options, [string[]]$Fallbacks = @(),
        [ValidateSet('surname2', 'middle')][string]$ThreeWordNames = 'surname2'
    )
    $ob = Get-ITCoreOnboardingSection -Config $Config
    $opts = ConvertTo-ITCoreStringList $Options
    if ($opts.Count -eq 0) { throw 'Choose at least one e-mail format.' }
    if ($null -eq $ob.naming) { $ob | Add-Member -NotePropertyName naming -NotePropertyValue ([pscustomobject]@{}) -Force }
    $ob.naming | Add-Member -NotePropertyName options -NotePropertyValue $opts -Force
    $ob.naming | Add-Member -NotePropertyName fallbacks -NotePropertyValue (ConvertTo-ITCoreStringList $Fallbacks) -Force
    $ob.naming | Add-Member -NotePropertyName threeWordNames -NotePropertyValue $ThreeWordNames -Force
    return $Config
}
function Save-ITCoreConfigFile {
    <#
    .SYNOPSIS
    Validates -Config with the rules of Import-ITCoreConfig, keeps a copy of the current file in config\backups (the last 10),
    then replaces config\itcore.config.json. Nothing is written when validation fails.
    #>
    param([Parameter(Mandatory)]$Config)
    $path = Get-ITCoreConfigPath
    $tmp = $path + '.new'
    try {
        $Config | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $tmp -Encoding UTF8
        [void](Import-ITCoreConfig -Path $tmp)
        $dir = Split-Path $path -Parent
        if (Test-Path -LiteralPath $path) {
            $bk = Join-Path $dir 'backups'
            New-Item -ItemType Directory -Path $bk -Force | Out-Null
            Copy-Item -LiteralPath $path -Destination (Join-Path $bk ('itcore.config.{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))) -Force
            Get-ChildItem -LiteralPath $bk -Filter 'itcore.config.*.json' | Sort-Object Name -Descending | Select-Object -Skip 10 | Remove-Item -Force -ErrorAction SilentlyContinue
        }
        Move-Item -LiteralPath $tmp -Destination $path -Force
        if (Get-Command Write-ITCoreLog -ErrorAction SilentlyContinue) { Write-ITCoreLog -Level AUDIT -Message 'Configuration changed from the Onboarding lists tab' }
    }
    finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } }
}
