# ITCore - bulk operations from a CSV file.
# Flow: Import-ITCoreBulkCsv (validate and preview) -> Invoke-ITCoreBulk (apply, audited, honours dry-run).
# CSV columns: Action,Identity for existing accounts, or FullName,Country,Company,Department,Title for new users.
# Actions: DisableUser, EnableUser, UnlockAccount, DisableComputer, EnableComputer

$Global:ITCoreBulkMaxRows = 500
$Global:ITCoreBulkActions = @('DisableUser', 'EnableUser', 'UnlockAccount', 'DisableComputer', 'EnableComputer')

function Import-ITCoreBulkCsv {
    <#
    .SYNOPSIS
    Reads a CSV and returns one plan row per line with Status Ready, Invalid or Blocked. Nothing is changed.
    #>
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { throw "File not found: $Path" }
    $rows = @(Import-Csv -LiteralPath $Path -Encoding UTF8)
    if ($rows.Count -eq 0) { throw 'The CSV file has no rows.' }
    if ($rows.Count -gt $Global:ITCoreBulkMaxRows) { throw "The CSV has $($rows.Count) rows. The limit is $($Global:ITCoreBulkMaxRows) per run." }

    $columns = $rows[0].PSObject.Properties.Name
    if ($columns -contains 'FullName' -and $columns -notcontains 'Action' -and $columns -notcontains 'Identity') {
        return (New-ITCoreBulkOnboardingPlan -Rows $rows)
    }
    foreach ($required in 'Action', 'Identity') {
        if ($columns -notcontains $required) { throw "The CSV must have the columns Action and Identity (missing: $required)." }
    }

    $seen = @{}
    $n = 0
    foreach ($row in $rows) {
        $n++
        $action = ([string]$row.Action).Trim()
        $identity = ([string]$row.Identity).Trim()
        $status = 'Ready'; $reason = ''

        if ($Global:ITCoreBulkActions -notcontains $action) {
            $status = 'Invalid'; $reason = "Unknown action '$action'. Use: $($Global:ITCoreBulkActions -join ', ')"
        }
        elseif ($identity -notmatch '^[A-Za-z0-9._\-\$]{1,64}$') {
            $status = 'Invalid'; $reason = 'Identity must be a SamAccountName or computer name (letters, digits, . _ - $).'
        }
        else {
            $key = "$action|$($identity.ToLowerInvariant())"
            if ($seen.ContainsKey($key)) { $status = 'Invalid'; $reason = "Duplicate of row $($seen[$key])" }
            else { $seen[$key] = $n }
        }

        [pscustomobject]@{
            Row      = $n
            Action   = $action
            Identity = $identity
            Status   = $status
            Reason   = $reason
            Result   = ''
        }
    }
}

function Test-ITCoreProtectedAccount {
    # True when the user belongs to any of access.protectedGroups. Used to refuse bulk disable/delete.
    param([Parameter(Mandatory)][string]$Identity)
    $groups = @(Get-ADPrincipalGroupMembership -Identity $Identity | ForEach-Object { $_.Name })
    foreach ($g in @($Global:Config.access.protectedGroups)) { if ($groups -contains $g) { return $true } }
    return $false
}

function Invoke-ITCoreBulk {
    <#
    .SYNOPSIS
    Applies the Ready rows of a plan. Each row is independent: one failure does not stop the rest.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$Plan,
        [scriptblock]$OnProgress
    )
    Assert-ITCoreCanWrite -Action 'Bulk operation'
    Initialize-ITCoreAdminCredential

    $i = 0
    foreach ($item in $Plan) {
        $i++
        if ($OnProgress) { & $OnProgress $i $Plan.Count $item }
        if ($item.Status -ne 'Ready') { $item.Result = 'Skipped'; continue }

        try {
            if ($item.Action -eq 'CreateUser') {
                $item.Result = Invoke-ITCoreBulkEmployee -Spec $item.Spec
                continue
            }
            if ($item.Action -eq 'DisableUser' -and (Test-ITCoreProtectedAccount -Identity $item.Identity)) {
                $item.Status = 'Blocked'; $item.Reason = 'Member of a protected group'; $item.Result = 'Skipped'
                Write-ITCoreLog -Level WARN -Message "Bulk DisableUser blocked (protected group) : $($item.Identity)"
                continue
            }
            switch ($item.Action) {
                'DisableUser'     { Disable-ITCoreEmployee -User $item.Identity }
                'EnableUser'      { Enable-ITCoreEmployee -User $item.Identity }
                'UnlockAccount'   { Unlock-ITCoreAccount -Identity $item.Identity }
                'DisableComputer' { Disable-ITCoreComputer -Name $item.Identity }
                'EnableComputer'  { Enable-ITCoreComputer -Name $item.Identity }
            }
            $item.Result = if ($Global:ITCoreDryRun) { 'DryRun (no change)' } else { 'OK' }
        }
        catch {
            $item.Result = 'Error: ' + $_.Exception.Message
        }
    }
    $done = @($Plan | Where-Object { $_.Result -like 'OK*' }).Count
    $warnings = @($Plan | Where-Object { $_.Result -like 'Warning*' }).Count
    $errors = @($Plan | Where-Object { $_.Result -like 'Error*' }).Count
    Write-ITCoreLog -Level AUDIT -Message ("Bulk run finished : {0} rows, {1} OK, {2} errors, {3} warnings" -f $Plan.Count, $done, $errors, $warnings)
    return $Plan
}
