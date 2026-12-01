# ITCore - offboarding: a list of independent steps run for one user.
# The UI chooses the steps and shows the summary; the logic here has no WPF in it.
# Steps: ad-user, computers, firewall, redmine, office365, slack, custom:<id>
# Requires: Actions.ps1, Bulk.ps1 (Test-ITCoreProtectedAccount), Custom.ps1, M365.ps1, Slack.ps1.

function Get-ITCoreUserComputers {
    <#
    .SYNOPSIS
    Computer accounts in the active computers OU whose ManagedBy is the user.
    #>
    param([Parameter(Mandatory)][string]$Sam)
    @(Get-ADComputer -SearchBase $Global:Config.ou.computers -Filter { ManagedBy -eq $Sam } -Properties ManagedBy)
}

function Disable-ITCoreUserComputers {
    # Disables every computer managed by the user. Returns the names (empty list when there are none).
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Sam)
    $names = New-Object System.Collections.Generic.List[string]
    foreach ($c in @(Get-ITCoreUserComputers -Sam $Sam)) {
        if ($PSCmdlet.ShouldProcess($c.Name, 'Disable computer')) { Disable-ITCoreComputer -Name $c.Name }
        $names.Add([string]$c.Name)
    }
    return $names.ToArray()
}

function New-ITCoreRedmineDefinition {
    # Builds the REST definition of the built-in Redmine integration so it runs through the same safe engine.
    $r = $Global:Config.integrations.redmine
    [pscustomobject]@{
        id          = 'redmine'
        label       = 'Redmine'
        enabled     = $true
        baseUrl     = ([string]$r.baseUrl).TrimEnd('/')
        headers     = [pscustomobject]@{ 'X-Redmine-API-Key' = [pscustomobject]@{ secret = [string]$r.secret }; Accept = 'application/json' }
        offboarding = [pscustomobject]@{
            steps = @(
                [pscustomobject]@{ name = 'find user'; method = 'GET'; path = '/users.json'; query = [pscustomobject]@{ name = '{sam}'; limit = '5' }
                    select = [pscustomobject]@{ list = 'users' }; saveAs = [pscustomobject]@{ id = 'id' }; onNotFound = 'skip' },
                [pscustomobject]@{ name = 'lock'; method = 'PUT'; path = '/users/{id}.json'; body = [pscustomobject]@{ user = [pscustomobject]@{ status = 3 } }; expect = @(200, 204) }
            )
        }
    }
}

function Remove-ITCoreFirewallHost {
    <#
    .SYNOPSIS
    Sophos UTM: deletes the network host objects whose comment is the user's name ("Jane Doe" for jane.doe), in every configured firewall.
    Returns one object per firewall: Firewall, Found, Deleted, Error.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Sam)
    if ($Sam -notmatch '^[A-Za-z0-9._\-]{1,64}$') { throw "The user name '$Sam' has characters that are not allowed." }
    $pattern = '*' + (Get-Culture).TextInfo.ToTitleCase(($Sam -replace '\.', ' ').ToLowerInvariant())
    $fw = $Global:Config.integrations.firewalls
    $results = New-Object System.Collections.Generic.List[object]

    foreach ($h in @($fw.hosts) | Where-Object { $_ -and $_.enabled -ne $false }) {
        $row = [pscustomobject]@{ Firewall = [string]$h.name; Found = 0; Deleted = 0; Error = '' }
        $skip = -not $PSCmdlet.ShouldProcess("$Sam on $($h.name)", 'Delete network host')
        try {
            Invoke-ITCoreAudited -Action "Delete firewall host ($($h.name))" -Target $Sam -WhatIfMode:$skip -ScriptBlock {
                $key = Get-ITCoreSecret -Name ([string]$h.secret) -AsPlainText
                if ([string]::IsNullOrEmpty($key)) { throw "No API key stored for $($h.name). Run Setup-ITCore.ps1 -UpdateSecrets." }
                $api = ([string]($fw.urlFormat -f $h.name)).TrimEnd('/') + '/objects/network/host/'
                if (([Uri]$api).Scheme -ne 'https') { throw "The firewall URL for $($h.name) must be https." }
                $token = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("token:$key"))
                $headers = @{ Authorization = "Basic $token"; Accept = 'application/json'; 'Content-Type' = 'application/json' }
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $hosts = @(Invoke-RestMethod -Uri $api -Method Get -Headers $headers -MaximumRedirection 0) | Where-Object { $_.comment -like $pattern }
                $row.Found = @($hosts).Count
                $headers['X-RESTD-ERR-ACK'] = 'all'
                foreach ($obj in @($hosts)) {
                    $ref = [string]$obj._ref
                    if ($ref -notmatch '^[A-Za-z0-9_\-]+$') { throw "Unexpected host reference '$ref'. Nothing else was deleted." }
                    Invoke-RestMethod -Uri ($api + $ref) -Method Delete -Headers $headers -MaximumRedirection 0 | Out-Null
                    $row.Deleted++
                }
            }
        }
        catch { $row.Error = $_.Exception.Message }
        $results.Add($row)
    }
    return $results.ToArray()
}

function New-ITCoreStepResult {
    param([string]$Step, [string]$Status, [string]$Detail = '')
    [pscustomobject]@{ Step = $Step; Status = $Status; Detail = $Detail }
}

function Get-ITCoreOffboardingStepLabel {
    param([string]$Step)
    switch -Wildcard ($Step) {
        'ad-user' { return 'Disable the AD account, move it and remove group memberships' }
        'computers' { return 'Disable the computers managed by the user' }
        'firewall' { return 'Remove the user from the firewall(s)' }
        'redmine' { return 'Lock the Redmine account' }
        'office365' { return 'Remove Microsoft 365 licenses' }
        'mailbox'   { return 'Convert Exchange Online mailbox to shared and apply the configured internal reply' }
        'slack' { return 'Deactivate the Slack account' }
        'custom:*' {
            $id = $Step.Substring(7)
            $ci = @($Global:Config.integrations.custom) | Where-Object { $_.id -eq $id } | Select-Object -First 1
            return $(if ($ci) { "Run the $($ci.label) steps" } else { "Run custom integration $id" })
        }
    }
    return $Step
}

function Invoke-ITCoreOffboarding {
    <#
    .SYNOPSIS
    Runs the selected steps for one user. Every step is independent: a failure is reported and the next step still runs.
    -User needs Sam, Upn and Mail. Returns one result per step: Done, Skipped, DryRun or Error.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$User,
        [Parameter(Mandatory)][string[]]$Steps
    )
    Assert-ITCoreCanWrite -Action 'Offboarding'
    Initialize-ITCoreAdminCredential
    $sam = [string]$User.Sam
    if ($sam -notmatch '^[A-Za-z0-9._\-]{1,64}$') { throw "The user name '$sam' has characters that are not allowed." }

    if (Test-ITCoreProtectedAccount -Identity $sam) {
        throw "$sam belongs to a protected group, so the offboarding was not started."
    }

    $upn = [string]$User.Upn
    $mail = if ($User.Mail) { [string]$User.Mail } else { $upn }
    $m365Upn = if ($upn) { $upn } else { $sam + $Global:MailSuffix }
    $out = New-Object System.Collections.Generic.List[object]
    $dry = [bool]$Global:ITCoreDryRun

    foreach ($step in $Steps) {
        try {
            switch -Wildcard ($step) {
                'ad-user' {
                    Disable-ITCoreEmployee -User $sam
                    $out.Add((New-ITCoreStepResult $step $(if ($dry) { 'DryRun' } else { 'Done' }) 'Disabled, moved to the disabled OU, groups removed'))
                }
                'computers' {
                    $names = @(Disable-ITCoreUserComputers -Sam $sam)
                    if ($names.Count -eq 0) { $out.Add((New-ITCoreStepResult $step 'Skipped' 'No computer is managed by this user')) }
                    else { $out.Add((New-ITCoreStepResult $step $(if ($dry) { 'DryRun' } else { 'Done' }) ($names -join ', '))) }
                }
                'firewall' {
                    $rows = @(Remove-ITCoreFirewallHost -Sam $sam)
                    $errors = @($rows | Where-Object { $_.Error })
                    $deleted = ($rows | Measure-Object -Property Deleted -Sum).Sum
                    $detail = ($rows | ForEach-Object { if ($_.Error) { "$($_.Firewall): $($_.Error)" } else { "$($_.Firewall): $($_.Deleted) of $($_.Found)" } }) -join '; '
                    $status = if ($errors.Count -gt 0) { 'Error' } elseif ($dry) { 'DryRun' } elseif ($deleted -eq 0) { 'Skipped' } else { 'Done' }
                    $out.Add((New-ITCoreStepResult $step $status $detail))
                }
                'redmine' {
                    $r = Invoke-ITCoreCustomOffboarding -Integration (New-ITCoreRedmineDefinition) -Sam $sam -Upn $upn -Email $mail
                    $out.Add((New-ITCoreStepResult $step $(if ($dry) { 'DryRun' } elseif ($r -eq 'Skipped') { 'Skipped' } else { 'Done' }) $(if ($r -eq 'Skipped') { 'No Redmine account found' } else { '' })))
                }
                'office365' {
                    if ($Steps -contains 'mailbox') {
                        $out.Add((New-ITCoreStepResult $step 'Skipped' 'Licenses were retained because mailbox preservation was selected.'))
                        continue
                    }
                    $removed = @(Remove-ITCoreM365AllLicenses -Upn $m365Upn)
                    if ($dry) { $out.Add((New-ITCoreStepResult $step 'DryRun' '')) }
                    elseif ($removed.Count -eq 0) { $out.Add((New-ITCoreStepResult $step 'Skipped' 'The user has no licenses')) }
                    else { $out.Add((New-ITCoreStepResult $step 'Done' ($removed -join ', '))) }
                }
                'mailbox' {
                    Set-ITCoreOffboardingMailbox -Upn $m365Upn
                    $out.Add((New-ITCoreStepResult $step $(if ($dry) { 'DryRun' } else { 'Done' }) ''))
                }
                'slack' {
                    if ($Global:Config.integrations.slack.mode -eq 'scim') {
                        Disable-ITCoreSlackUser -Email $mail
                        $out.Add((New-ITCoreStepResult $step $(if ($dry) { 'DryRun' } else { 'Done' }) ''))
                    }
                    else {
                        $out.Add((Invoke-ITCoreSlackRobot -Email $upn))
                    }
                }
                'custom:*' {
                    $id = $step.Substring(7)
                    $ci = @($Global:Config.integrations.custom) | Where-Object { $_.id -eq $id -and $_.enabled -eq $true } | Select-Object -First 1
                    if (-not $ci) { throw "Custom integration '$id' is not enabled." }
                    $r = Invoke-ITCoreCustomOffboarding -Integration $ci -Sam $sam -Upn $upn -Email $mail
                    $out.Add((New-ITCoreStepResult $step $(if ($dry) { 'DryRun' } elseif ($r -eq 'Skipped') { 'Skipped' } else { 'Done' }) ''))
                }
                default { throw "Unknown offboarding step '$step'." }
            }
        }
        catch { $out.Add((New-ITCoreStepResult $step 'Error' $_.Exception.Message)) }
    }
    $summary = ($out | ForEach-Object { "$($_.Step)=$($_.Status)" }) -join ', '
    Write-ITCoreLog -Level AUDIT -Message "Offboarding finished : $sam : $summary"
    return $out.ToArray()
}

function Invoke-ITCoreSlackRobot {
    # Legacy mode: starts the Selenium robot. The password is passed on the command line (visible to other
    # processes while it runs), which is why mode 'scim' is recommended.
    param([Parameter(Mandatory)][string]$Email)
    $cfg = $Global:Config.integrations.slack
    if ($Global:ITCoreDryRun) { return (New-ITCoreStepResult 'slack' 'DryRun' 'Robot not started') }
    $pw = Get-ITCoreSecret -Name ([string]$cfg.secret) -AsPlainText
    if ([string]::IsNullOrEmpty($pw)) { throw 'Slack admin password not found. Run Setup-ITCore.ps1 -UpdateSecrets.' }
    if ($Email -notmatch '^[^@\s"\\]+@[^@\s"\\]+$') { throw "Invalid e-mail address: $Email" }
    Write-ITCoreLog -Level AUDIT -Message "Slack robot started : $Email"
    Start-Process cmd.exe -ArgumentList '/c', $cfg.robotPath, '-admin', $cfg.adminUser, '-password', $pw, '-user', "`"$Email`""
    return (New-ITCoreStepResult 'slack' 'Done' 'Robot started; check Slack to confirm')
}
