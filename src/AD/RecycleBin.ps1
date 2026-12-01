# Reads and restores deleted AD users and computers via the domain's existing Recycle Bin.
function Test-ITCoreCanShowRecycleBin {
    return ($Global:ITCoreRole -eq 'admin' -and ($Global:Config.access.recycleBinEnabled -eq $true -or $Global:ITCoreDemo))
}

function Get-ITCoreRecycleBinConnection {
    Assert-ITCoreCanWrite 'Access the AD Recycle Bin'
    if ($Global:Config.access.recycleBinEnabled -ne $true -and -not $Global:ITCoreDemo) {
        throw 'Enable access.recycleBinEnabled in ITCore to use the AD Recycle Bin.'
    }
    $dn = [string]$Global:Config.domain.baseDn
    $server = [string]$Global:Config.domain.dnsName
    if (-not $dn -or -not $server) { throw 'The configured directory domain is missing.' }
    $connection = Get-ITCoreAuth
    $connection.Server = $server
    if (-not $Global:ITCoreDemo) {
        $feature = Get-ADOptionalFeature -Identity 'Recycle Bin Feature' -ErrorAction Stop @connection
        if (-not @($feature.EnabledScopes | Where-Object { $_ }).Count) {
            throw 'The AD Recycle Bin is not enabled in this forest.'
        }
    }
    return $connection
}

function Get-ITCoreDeletedAccounts {
    $connection = Get-ITCoreRecycleBinConnection
    if ($Global:ITCoreDemo) {
        [pscustomobject]@{ Name = 'Former Demo User'; Account = 'former.demo'; Type = 'user'; OriginalParent = $Global:Config.ou.employees; Changed = (Get-Date).AddDays(-2); ObjectGuid = 'bf6ac453-ec01-4cf7-b562-b47643f35258' }
        return
    }
    $props = 'lastKnownParent', 'msDS-LastKnownRDN', 'sAMAccountName', 'whenChanged'
    $limit = (Get-ITCoreReportMaxRows) + 1
    Get-ADObject -SearchBase $Global:Config.domain.baseDn -IncludeDeletedObjects -ResultSetSize $limit -Filter {
        (isDeleted -eq $true) -and -not (isRecycled -eq $true) -and ((objectClass -eq 'user') -or (objectClass -eq 'computer'))
    } -Properties $props -ErrorAction Stop @connection | Where-Object { $_.ObjectClass -in 'user', 'computer' -and $_.lastKnownParent -and $_.'msDS-LastKnownRDN' } | ForEach-Object {
        [pscustomobject]@{
            Name = [string]$_.'msDS-LastKnownRDN'; Account = [string]$_.sAMAccountName; Type = [string]$_.ObjectClass
            OriginalParent = [string]$_.lastKnownParent; Changed = $_.whenChanged; ObjectGuid = [string]$_.ObjectGUID
        }
    }
}

function Restore-ITCoreDeletedAccount {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][guid]$ObjectGuid, [Parameter(Mandatory)][string]$OriginalParent)

    if ($Global:ITCoreRole -ne 'admin') { throw 'Only ITCore administrators can restore deleted accounts.' }
    $connection = Get-ITCoreRecycleBinConnection
    $suffix = ',' + $Global:Config.domain.baseDn
    if ($OriginalParent -ne $Global:Config.domain.baseDn -and -not $OriginalParent.EndsWith($suffix, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The original location is outside the configured domain.'
    }
    if (-not $Global:ITCoreDemo) {
        $record = Get-ADObject -Identity $ObjectGuid -IncludeDeletedObjects -Properties lastKnownParent, 'msDS-LastKnownRDN', isRecycled -ErrorAction Stop @connection
        if (-not $record.Deleted -or $record.isRecycled -or $record.ObjectClass -notin 'user', 'computer' -or
            -not $record.'msDS-LastKnownRDN' -or $OriginalParent -ne $record.lastKnownParent) {
            throw 'The deleted account or its original location changed. Refresh the report and select it again.'
        }
        $parent = Get-ADObject -Identity $OriginalParent -ErrorAction Stop @connection
        if ($parent.ObjectClass -notin 'organizationalUnit', 'container', 'domainDNS') { throw 'The original container is unavailable.' }
    }
    $skip = -not $PSCmdlet.ShouldProcess([string]$ObjectGuid, "Restore account to $OriginalParent")
    Invoke-ITCoreAudited -Action 'Restore deleted account' -Target ([string]$ObjectGuid) -WhatIfMode:$skip -ScriptBlock {
        Restore-ADObject -Identity $ObjectGuid -TargetPath $OriginalParent -Confirm:$false -ErrorAction Stop @connection
    }
}
