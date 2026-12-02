<#
.SYNOPSIS
Checks config\itcore.config.json against your Active Directory before the first use. Read-only.
.DESCRIPTION
Looks for the domain, the OUs, the groups, the onboarding groups and managers, and the secrets of the enabled integrations.
For configured features, also checks delegated groups and OUs, the AD Recycle Bin, Security log access and the Exchange module.
Prints [ OK ], [WARN] or [FAIL] for each, with what to do. Exit code 1 when something failed.
Run it on a computer joined to the domain, as the user who will use ITCore. Then try the program with "safety": { "dryRun": true }.
.EXAMPLE
.\tools\Test-Setup.ps1
#>
$root = Split-Path $PSScriptRoot -Parent
$Global:ITCoreRoot = $root
. (Join-Path $root 'src\Core\Logging.ps1')
. (Join-Path $root 'src\Core\Config.ps1')
. (Join-Path $root 'src\Integrations\Custom.ps1')
. (Join-Path $root 'src\AD\Naming.ps1')
. (Join-Path $root 'src\Core\Preflight.ps1')
try { $config = Import-ITCoreConfig }
catch { Write-Host $_.Exception.Message -ForegroundColor Red; exit 1 }
if (Get-Module -ListAvailable -Name ActiveDirectory) { Import-Module ActiveDirectory }
$results = @(Test-ITCoreSetup -Config $config)
Write-Host (Format-ITCoreSetupReport -Results $results)
if (@($results | Where-Object { $_.Status -eq 'Fail' }).Count -gt 0) { exit 1 }
