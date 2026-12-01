<#
.SYNOPSIS
Creates or updates the ITCore configuration for your Active Directory.

.DESCRIPTION
Detects the domain when the ActiveDirectory module is available, asks for the values
ITCore needs and writes config\itcore.config.json. With -UpdateSecrets it only asks for
the passwords/API keys of the integrations that are enabled in the configuration.
Secrets are stored encrypted for the current Windows user (DPAPI) in infos\secrets.

.EXAMPLE
.\Setup-ITCore.ps1

.EXAMPLE
.\Setup-ITCore.ps1 -UpdateSecrets
.EXAMPLE
.\Setup-ITCore.ps1 -Unattended                              # no questions: detects the domain, dry-run on
.\Setup-ITCore.ps1 -Unattended -ConfigTemplate \\server\share\itcore.config.json
#>
[CmdletBinding()]
param(
    [switch]$UpdateSecrets,
    [string]$AddIntegration,
    [string]$RemoveIntegration,
    [switch]$ListIntegrations,
    [switch]$Unattended,
    [string]$ConfigTemplate
)

$ErrorActionPreference = 'Stop'
$Global:ITCoreRoot = $PSScriptRoot
. (Join-Path $PSScriptRoot 'src\Core\Config.ps1')

$configPath  = Get-ITCoreConfigPath
$examplePath = Join-Path $PSScriptRoot 'config\itcore.config.example.json'

function Read-Default {
    param([string]$Prompt, [string]$Default)
    if ($Unattended) { return $Default }
    $answer = Read-Host "$Prompt [$Default]"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
    return $answer.Trim()
}

function Read-SecretFor {
    param([string]$Name, [string]$Description)
    $existing = Get-ITCoreSecret -Name $Name
    $suffix = if ($existing) { ' (Enter keeps the stored value)' } else { '' }
    $value = Read-Host "$Description$suffix" -AsSecureString
    if ($value.Length -gt 0) {
        Set-ITCoreSecret -Name $Name -Value $value
        Write-Host "  stored: $Name" -ForegroundColor Green
    }
    elseif (-not $existing) {
        Write-Host "  skipped: $Name (feature will ask you to run this again)" -ForegroundColor Yellow
    }
}

function Update-Secrets {
    param($Config)
    foreach ($s in @(Get-ITCoreRequiredSecrets -Config $Config)) { Read-SecretFor -Name $s.Name -Description $s.Description }
}

. (Join-Path $PSScriptRoot 'src\Integrations\Custom.ps1')
. (Join-Path $PSScriptRoot 'src\AD\Naming.ps1')
. (Join-Path $PSScriptRoot 'src\Core\Preflight.ps1')
$presetDir = Join-Path $PSScriptRoot 'config\integrations'

function Get-ConfigObject {
    if (-not (Test-Path -LiteralPath $configPath)) { throw "There is no configuration yet. Run .\Setup-ITCore.ps1 first." }
    return (Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Save-ConfigObject($cfg) {
    $cfg | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $configPath -Encoding UTF8
}

if ($ListIntegrations) {
    Write-Host 'Templates (config\integrations):'
    foreach ($f in Get-ChildItem -LiteralPath $presetDir -Filter *.json -ErrorAction SilentlyContinue) {
        $p = Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json
        Write-Host ("  {0,-10} {1}" -f $p.integration.id, (($p.description -split '\. ')[0]))
    }
    $cfg = Get-ConfigObject
    Write-Host "`nConfigured in this installation:"
    $configured = @($cfg.integrations.custom)
    if ($configured.Count -eq 0 -or $null -eq $configured[0]) { Write-Host '  (none)' }
    else { foreach ($c in $configured) { Write-Host ("  {0,-10} {1}  enabled={2}" -f $c.id, $c.label, $c.enabled) } }
    Write-Host "`nAdd one:     .\Setup-ITCore.ps1 -AddIntegration okta"
    Write-Host 'Write yours: see docs\INTEGRATIONS.md'
    return
}

if ($RemoveIntegration) {
    $cfg = Get-ConfigObject
    $before = @($cfg.integrations.custom)
    $after = @($before | Where-Object { $_ -and $_.id -ne $RemoveIntegration })
    if ($after.Count -eq $before.Count) { throw "No integration with id '$RemoveIntegration' in the configuration." }
    $cfg.integrations | Add-Member -NotePropertyName custom -NotePropertyValue $after -Force
    Save-ConfigObject $cfg
    Write-Host "Removed '$RemoveIntegration' from the configuration. Its stored secret (if any) stays in infos\secrets; delete the file if you do not need it." -ForegroundColor Green
    return
}

if ($AddIntegration) {
    if ($AddIntegration -notmatch '^[a-z0-9-]{1,31}$') { throw 'Use a template name such as okta, github or redmine (see -ListIntegrations).' }
    $presetPath = Join-Path $presetDir "$AddIntegration.json"
    if (-not (Test-Path -LiteralPath $presetPath)) { throw "No template named '$AddIntegration'. Run .\Setup-ITCore.ps1 -ListIntegrations." }

    $preset = Get-Content -LiteralPath $presetPath -Raw -Encoding UTF8 | ConvertFrom-Json
    Write-Host $preset.description -ForegroundColor Cyan
    Write-Host ''
    $json = ($preset.integration | ConvertTo-Json -Depth 20)
    foreach ($prompt in @($preset.prompts)) {
        $answer = (Read-Host $prompt.label).Trim()
        if ([string]::IsNullOrWhiteSpace($answer)) { throw "A value is required for: $($prompt.label)" }
        if ($answer -match '[\s"\\]') { throw 'The value cannot contain spaces, quotes or backslashes.' }
        $json = $json.Replace("CHANGE-ME:$($prompt.key)", $answer)
    }
    $integration = $json | ConvertFrom-Json

    $problems = Test-ITCoreCustomIntegration -Definition $integration
    if ($problems.Count -gt 0) { throw ("The integration is not valid:`n - " + ($problems -join "`n - ")) }

    foreach ($h in $integration.headers.PSObject.Properties) {
        if ($h.Value -isnot [string] -and $h.Value.secret) { Read-SecretFor -Name $h.Value.secret -Description "Secret for $($integration.label) ($($h.Name))" }
    }

    $cfg = Get-ConfigObject
    if ($null -eq $cfg.integrations.PSObject.Properties['custom']) { $cfg.integrations | Add-Member -NotePropertyName custom -NotePropertyValue @() }
    $others = @($cfg.integrations.custom | Where-Object { $_ -and $_.id -ne $integration.id })
    $cfg.integrations.custom = @($others + $integration)
    Save-ConfigObject $cfg
    Import-ITCoreConfig -Path $configPath | Out-Null
    Write-Host "Added '$($integration.id)'. It now appears as an option in the Offboarding tab. Tip: test it first with ""safety"": { ""dryRun"": true }." -ForegroundColor Green
    return
}
if ($UpdateSecrets) {
    $config = Import-ITCoreConfig
    Update-Secrets -Config $config
    return
}

if ($Unattended -and (Test-Path $configPath)) { Write-Host "Configuration already exists ($configPath). Left untouched."; return }
if ($ConfigTemplate) {
    if (Test-Path $configPath) { throw "A configuration already exists at $configPath. Delete it first if you want to replace it with the template." }
    if (-not (Test-Path -LiteralPath $ConfigTemplate)) { throw "Template not found: $ConfigTemplate" }
    $dir = Split-Path $configPath -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Copy-Item -LiteralPath $ConfigTemplate -Destination $configPath -Force
    try { Import-ITCoreConfig -Path $configPath | Out-Null; Write-Host "Configuration copied from the template and validated: $configPath" -ForegroundColor Green }
    catch { Remove-Item -LiteralPath $configPath -Force; throw "The template is not a valid configuration: $($_.Exception.Message)" }
    return
}
if ((Test-Path $configPath) -and -not $Unattended -and (Read-Host "Config already exists at $configPath. Overwrite? (y/N)") -notmatch '^[yY]') {
    Write-Host 'Nothing changed.'
    return
}

# Detect the domain when possible.
$detected = $null
try {
    Import-Module ActiveDirectory -ErrorAction Stop
    $detected = Get-ADDomain
}
catch { Write-Host 'ActiveDirectory module/domain not detected.' -ForegroundColor Yellow }
if (-not $detected -and $Unattended -and $env:USERDNSDOMAIN) {
    # No RSAT: the domain of the logged-on user is enough to build the default base DN.
    $dns = $env:USERDNSDOMAIN.ToLowerInvariant()
    $detected = [pscustomobject]@{ DistinguishedName = (('DC=' + ($dns -split '\.' -join ',DC='))); DNSRoot = $dns }
}
if (-not $detected -and $Unattended) {
    Write-Host 'Unattended setup: no domain detected (this PC is not joined to one). Run .\Setup-ITCore.ps1 or use -ConfigTemplate.' -ForegroundColor Yellow
    return
}

$baseDnDefault = if ($detected) { $detected.DistinguishedName } else { 'DC=ad,DC=example,DC=com' }
$dnsDefault    = if ($detected) { $detected.DNSRoot } else { 'ad.example.com' }

$config = Get-Content -LiteralPath $examplePath -Raw | ConvertFrom-Json

$config.organization.toolTitle = Read-Default 'Tool title' $config.organization.toolTitle
$config.organization.trayText  = Read-Default 'Tray icon text (max 63 chars)' $config.organization.trayText
$config.organization.author    = Read-Default 'Author shown in About' $config.organization.author

$baseDn = Read-Default 'Base DN' $baseDnDefault
$config.domain.baseDn      = $baseDn
$config.domain.dnsName     = Read-Default 'Domain DNS name' $dnsDefault
$labels = $config.domain.dnsName.Split('.')
$config.domain.emailDomain = Read-Default 'E-mail domain (UPN suffix)' $(if ($labels.Count -gt 2) { ($labels | Select-Object -Skip 1) -join '.' } else { $config.domain.dnsName })

$config.access.adminGroup = Read-Default 'AD group allowed to use the tool' $config.access.adminGroup

$config.ou.employees         = Read-Default 'OU for active employees'          "OU=Employees,$baseDn"
$config.ou.disabledEmployees = Read-Default 'OU for disabled employees'        "OU=Disabled Employees,$baseDn"
$config.ou.computers         = Read-Default 'OU for active computers'          "OU=Domain Computers,$baseDn"
$config.ou.disabledComputers = Read-Default 'OU for disabled computers'        "OU=Disabled Domain Computers,$baseDn"

# E-mail format for new employees: choose from the common formats (see docs\NAMING.md) or type your own pattern.
Write-Host ''
Write-Host 'E-mail / user name formats (example for Jane Doe):' -ForegroundColor Cyan
$sample = Split-ITCorePersonName -FullName 'Jane Doe'
$tokens = Get-ITCoreNameTokens -Person $sample
foreach ($alias in $Global:ITCoreNameAliases.Keys) {
    $example = Expand-ITCoreNamePattern -Pattern $Global:ITCoreNameAliases[$alias] -Tokens $tokens
    if ($example) { Write-Host ('  {0,-14} {1}' -f $alias, ($example + '@' + $config.domain.emailDomain)) }
}
$answer = Read-Default 'Formats to offer, separated by commas (the first one is the default)' 'first.last'
$formats = @($answer -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$bad = @($formats | ForEach-Object { Test-ITCoreNamePattern -Pattern (Resolve-ITCoreNamePattern $_) } | Where-Object { $_ })
if ($bad.Count -gt 0) { throw ('Invalid format: ' + ($bad -join ' ')) }
$config.onboarding.naming.options = $formats
$three = Read-Default 'Names with three words are: "surname2" (given + 2 surnames) or "middle" (given + middle + surname)' 'surname2'
if (@('surname2', 'middle') -notcontains $three) { throw "Use 'surname2' or 'middle'." }
$config.onboarding.naming.threeWordNames = $three
# Optional sections stay disabled until you edit the JSON (companies, countries, departments, integrations).
if ($Unattended) { $config.safety.dryRun = $true }
$config.onboarding.enabled = $false
$config.onboarding.groupContainer = "CN=Users,$baseDn"
foreach ($name in 'firewalls', 'redmine', 'office365', 'slack') { $config.integrations.$name.enabled = $false }

$dir = Split-Path $configPath -Parent
if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
$config | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $configPath -Encoding UTF8

try { Import-ITCoreConfig -Path $configPath | Out-Null; Write-Host "Configuration saved and validated: $configPath" -ForegroundColor Green }
catch { Write-Host $_.Exception.Message -ForegroundColor Red; return }

Write-Host @"

Next steps:
  - To use onboarding or integrations, set "enabled": true in the file and fill in the lists
    (see config\itcore.config.example.json for the structure and docs\CONFIGURATION.md for details).
  - Then run: .\Setup-ITCore.ps1 -UpdateSecrets
"@
