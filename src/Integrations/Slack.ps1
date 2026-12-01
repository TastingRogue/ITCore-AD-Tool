# ITCore - Slack deactivation through the official SCIM API (replaces the Selenium robot).
# Needs a Slack paid plan with SCIM and an admin token stored with Setup-ITCore.ps1 -UpdateSecrets.
# Docs: https://docs.slack.dev/admins/scim-api/  (DELETE /Users/<id> deactivates the user)

function Disable-ITCoreSlackUser {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Email)

    # The e-mail ends up inside a SCIM filter string, so reject quotes, backslashes and spaces.
    if ($Email -notmatch '^[^@\s"\\]+@[^@\s"\\]+$') { throw "Invalid e-mail address: $Email" }

    $cfg = $Global:Config.integrations.slack
    $base = if ($cfg.scimBaseUrl) { ([string]$cfg.scimBaseUrl).TrimEnd('/') } else { 'https://api.slack.com/scim/v2' }
    $skip = -not $PSCmdlet.ShouldProcess($Email, 'Deactivate Slack user')

    Invoke-ITCoreAudited -Action 'Deactivate Slack user' -Target $Email -WhatIfMode:$skip -ScriptBlock {
        $token = Get-ITCoreSecret -Name $cfg.secret -AsPlainText
        if ([string]::IsNullOrEmpty($token)) { throw 'Slack SCIM token not found. Run Setup-ITCore.ps1 -UpdateSecrets.' }
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $headers = @{ Authorization = "Bearer $token"; Accept = 'application/json' }

        $filter = [uri]::EscapeDataString('email eq "' + $Email + '"')
        $found = Invoke-RestMethod -Uri "$base/Users?filter=$filter" -Headers $headers -Method Get
        $users = @($found.Resources)
        if ($users.Count -eq 0) { throw "No Slack user with e-mail $Email." }
        if ($users.Count -gt 1) { throw "More than one Slack user matches $Email. Nothing was changed." }

        $id = [string]$users[0].id
        if ($id -notmatch '^[UW][A-Z0-9]+$') { throw "Unexpected Slack user id '$id'." }
        if ($users[0].active -eq $false) { return }
        Invoke-RestMethod -Uri "$base/Users/$id" -Headers $headers -Method Delete | Out-Null
    }
}
