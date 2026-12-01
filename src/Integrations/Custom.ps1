# ITCore - integrations defined in configuration (no code needed).
#
# integrations.custom[] describes a web service with a REST API. Each entry can add an offboarding action
# (a checkbox in the Offboarding tab) made of ordered HTTP steps. Example (Okta):
#   { "id": "okta", "label": "Okta", "enabled": true, "baseUrl": "https://acme.okta.com",
#     "headers": { "Authorization": { "prefix": "SSWS ", "secret": "okta-token" }, "Accept": "application/json" },
#     "offboarding": { "steps": [
#        { "name": "find", "method": "GET", "path": "/api/v1/users/{email}", "saveAs": { "id": "id" }, "onNotFound": "skip" },
#        { "name": "deactivate", "method": "POST", "path": "/api/v1/users/{id}/lifecycle/deactivate" } ] } }
#
# Placeholders: {sam}, {upn}, {email} (from the user), plus variables saved by earlier steps with "saveAs".
# Safety rules enforced here (not optional):
#   - https only, always to the host of baseUrl; redirects are never followed (the token would leak to another host)
#   - user values must match a strict character set; saved values too; everything is URL-encoded in paths and queries
#   - bodies are built as objects and serialized, so a value can never break out of the JSON
#   - secrets come from the DPAPI store; nothing sensitive (headers, bodies, tokens) is written to the log
#   - runs through Invoke-ITCoreAudited: audited, blocked for read-only roles, simulated in dry-run mode

$Global:ITCoreCustomMethods = @('GET', 'POST', 'PUT', 'PATCH', 'DELETE')
$Global:ITCoreBuiltinVars = @('sam', 'upn', 'email')

function Get-ITCoreCustomIntegrations {
    param([switch]$WithOffboarding)
    $list = @($Global:Config.integrations.custom) | Where-Object { $_ -and $_.enabled -eq $true }
    if ($WithOffboarding) { $list = $list | Where-Object { $_.offboarding -and @($_.offboarding.steps).Count -gt 0 } }
    return @($list)
}

function Test-ITCoreCustomIntegration {
    <#
    .SYNOPSIS
    Returns a list of problems in one integration definition (empty list = valid).
    #>
    param([Parameter(Mandatory)]$Definition)
    $p = New-Object System.Collections.Generic.List[string]
    $id = [string]$Definition.id
    $where = if ($id) { "integrations.custom['$id']" } else { 'integrations.custom[?]' }

    if ($id -notmatch '^[a-z0-9][a-z0-9-]{0,30}$') { $p.Add("$where.id must be 1-31 chars: lowercase letters, digits and '-'") }
    if ([string]::IsNullOrWhiteSpace([string]$Definition.label)) { $p.Add("$where.label is required") }

    $uri = $null
    if (-not [Uri]::TryCreate([string]$Definition.baseUrl, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ne 'https') {
        $p.Add("$where.baseUrl must be an https URL")
    }
    elseif ($uri.Query -or $uri.Fragment -or $uri.UserInfo) { $p.Add("$where.baseUrl must not contain a query, fragment or credentials") }

    if ($Definition.headers) {
        foreach ($h in $Definition.headers.PSObject.Properties) {
            if ($h.Name -notmatch '^[A-Za-z0-9\-]{1,64}$') { $p.Add("$where.headers: invalid header name '$($h.Name)'") }
            $v = $h.Value
            if ($v -is [string]) {
                if ($v -match '[\r\n]') { $p.Add("$where.headers.$($h.Name) contains a line break") }
            }
            elseif ($v.secret) {
                if ([string]$v.secret -notmatch '^[A-Za-z0-9._-]{1,64}$') { $p.Add("$where.headers.$($h.Name).secret has an invalid secret name") }
                if ($v.prefix -and ([string]$v.prefix -match '[\r\n]')) { $p.Add("$where.headers.$($h.Name).prefix contains a line break") }
            }
            else { $p.Add("$where.headers.$($h.Name) must be text or { ""secret"": ""name"" }") }
        }
    }

    if (($Definition | ConvertTo-Json -Depth 12 -Compress) -match 'CHANGE-ME') {
        $p.Add("$where still contains CHANGE-ME placeholders. Run Setup-ITCore.ps1 -AddIntegration, or edit the file.")
    }
    if ($Definition.offboarding) {
        $steps = @($Definition.offboarding.steps)
        if ($steps.Count -eq 0) { $p.Add("$where.offboarding.steps is empty") }
        if ($steps.Count -gt 10) { $p.Add("$where.offboarding.steps has more than 10 steps") }
        $known = New-Object System.Collections.Generic.List[string]
        $Global:ITCoreBuiltinVars | ForEach-Object { $known.Add($_) }
        $n = 0
        foreach ($s in $steps) {
            $n++
            $sw = "$where.offboarding.steps[$n]"
            if ($Global:ITCoreCustomMethods -notcontains ([string]$s.method).ToUpperInvariant()) { $p.Add("$sw.method must be one of $($Global:ITCoreCustomMethods -join ', ')") }
            if (([string]$s.path) -notmatch '^/[^\s]*$') { $p.Add("$sw.path must start with '/' and have no spaces") }
            if (([string]$s.path) -match '\.\./|//') { $p.Add("$sw.path must not contain '..' or '//'") }
            if ($s.expect) { foreach ($c in @($s.expect)) { if ($c -isnot [int] -and $c -isnot [long]) { $p.Add("$sw.expect must be a list of status codes (numbers)") } } }
            if ($s.onNotFound -and @('skip', 'error') -notcontains [string]$s.onNotFound) { $p.Add("$sw.onNotFound must be 'skip' or 'error'") }

            if ($s.skipWhen) {
                if ([string]::IsNullOrWhiteSpace([string]$s.skipWhen.path)) { $p.Add("$sw.skipWhen.path is required") }
                if (@($s.skipWhen.values).Count -eq 0) { $p.Add("$sw.skipWhen.values must list at least one value") }
            }

            $texts = @([string]$s.path)
            if ($s.query) { $texts += @($s.query.PSObject.Properties | ForEach-Object { [string]$_.Value }) }
            if ($s.body) { $texts += @(($s.body | ConvertTo-Json -Depth 10 -Compress)) }
            foreach ($tx in $texts) {
                foreach ($m in [regex]::Matches($tx, '\{([A-Za-z][A-Za-z0-9_]*)\}')) {
                    if ($known -notcontains $m.Groups[1].Value) { $p.Add("$sw uses {$($m.Groups[1].Value)} before any step saves it") }
                }
            }
            if ($s.saveAs) {
                foreach ($v in $s.saveAs.PSObject.Properties) {
                    if ($v.Name -notmatch '^[A-Za-z][A-Za-z0-9_]{0,30}$') { $p.Add("$sw.saveAs: invalid variable name '$($v.Name)'") }
                    elseif ($known -notcontains $v.Name) { $known.Add($v.Name) }
                }
            }
        }
    }
    return , $p.ToArray()
}

function Get-ITCoreJsonPathValue {
    # Minimal path reader: "id", "data.user.id", "Resources[0].id". Returns $null when missing.
    param($Object, [string]$Path)
    $cur = $Object
    foreach ($part in ($Path.TrimStart('$', '.') -split '\.')) {
        if ($null -eq $cur) { return $null }
        $m = [regex]::Match($part, '^([A-Za-z0-9_\-]+)(?:\[(\d+)\])?$')
        if (-not $m.Success) { return $null }
        $prop = $cur.PSObject.Properties[$m.Groups[1].Value]
        if (-not $prop) { return $null }
        $cur = $prop.Value
        if ($m.Groups[2].Success) {
            $arr = @($cur); $idx = [int]$m.Groups[2].Value
            if ($idx -ge $arr.Count) { return $null }
            $cur = $arr[$idx]
        }
    }
    return $cur
}

function Expand-ITCoreTemplate {
    # Replaces {name} with values. $Encoder runs on each value (URL-encoding for paths/queries, identity for JSON strings).
    param([string]$Text, [hashtable]$Vars, [scriptblock]$Encoder = { param($v) $v })
    return [regex]::Replace($Text, '\{([A-Za-z][A-Za-z0-9_]*)\}', {
            param($m)
            $name = $m.Groups[1].Value
            if (-not $Vars.ContainsKey($name)) { throw "The template uses {$name} but no value is available." }
            & $Encoder ([string]$Vars[$name])
        })
}

function Expand-ITCoreBody {
    # Walks an object tree and expands placeholders in every string (never builds JSON by string concatenation).
    param($Node, [hashtable]$Vars)
    if ($null -eq $Node) { return $null }
    if ($Node -is [string]) { return (Expand-ITCoreTemplate -Text $Node -Vars $Vars) }
    if ($Node -is [System.Management.Automation.PSCustomObject]) {
        $o = [ordered]@{}
        foreach ($p in $Node.PSObject.Properties) { $o[$p.Name] = Expand-ITCoreBody -Node $p.Value -Vars $Vars }
        return [pscustomobject]$o
    }
    if ($Node -is [System.Collections.IEnumerable]) { return @($Node | ForEach-Object { Expand-ITCoreBody -Node $_ -Vars $Vars }) }
    return $Node
}

function Test-ITCoreSafeValue {
    param([string]$Value, [string]$Kind)
    switch ($Kind) {
        'user' { return ($Value -match '^[A-Za-z0-9._%+\-@]{1,254}$') }
        'saved' { return ($Value -match '^[A-Za-z0-9._\-:|=@+]{1,200}$') }
    }
    return $false
}

function Invoke-ITCoreHttp {
    # Thin wrapper over Invoke-WebRequest so tests can mock it. Returns StatusCode and Content for ANY status.
    param([string]$Uri, [string]$Method, [hashtable]$Headers, [string]$Body, [int]$TimeoutSec = 20)
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $args = @{ Uri = $Uri; Method = $Method; Headers = $Headers; UseBasicParsing = $true; TimeoutSec = $TimeoutSec; MaximumRedirection = 0; ErrorAction = 'Stop' }
    if ($Body) { $args.Body = $Body; $args.ContentType = 'application/json' }
    try {
        $r = Invoke-WebRequest @args
        return [pscustomobject]@{ StatusCode = [int]$r.StatusCode; Content = [string]$r.Content }
    }
    catch {
        $resp = $_.Exception.Response
        if ($null -ne $resp) {
            $text = ''
            try { $sr = New-Object IO.StreamReader($resp.GetResponseStream()); $text = $sr.ReadToEnd(); $sr.Dispose() } catch { }
            return [pscustomobject]@{ StatusCode = [int]$resp.StatusCode; Content = $text }
        }
        throw
    }
}

function Get-ITCoreCustomHeaders {
    param($Definition)
    $h = @{}
    if ($Definition.headers) {
        foreach ($p in $Definition.headers.PSObject.Properties) {
            if ($p.Value -is [string]) { $h[$p.Name] = $p.Value }
            else {
                $secret = Get-ITCoreSecret -Name ([string]$p.Value.secret) -AsPlainText
                if ([string]::IsNullOrEmpty($secret)) { throw "The secret '$($p.Value.secret)' for $($Definition.label) is not stored. Run Setup-ITCore.ps1 -UpdateSecrets." }
                $h[$p.Name] = ([string]$p.Value.prefix) + $secret
            }
        }
    }
    return $h
}

function Invoke-ITCoreCustomOffboarding {
    <#
    .SYNOPSIS
    Runs the offboarding steps of one custom integration for one user.
    Returns 'Done' or 'Skipped' (the user does not exist in that service).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]$Integration,
        [Parameter(Mandatory)][string]$Sam,
        [Parameter(Mandatory)][string]$Upn,
        [string]$Email
    )
    if (-not $Email) { $Email = $Upn }
    $problems = Test-ITCoreCustomIntegration -Definition $Integration
    if ($problems.Count -gt 0) { throw "Invalid integration definition:`n - " + ($problems -join "`n - ") }

    $skip = -not $PSCmdlet.ShouldProcess("$Sam ($($Integration.label))", 'Run offboarding steps')
    $script:ITCoreCustomResult = 'Done'
    Invoke-ITCoreAudited -Action "Offboarding in $($Integration.label)" -Target $Sam -WhatIfMode:$skip -ScriptBlock {
        $vars = @{ sam = $Sam; upn = $Upn; email = $Email }
        foreach ($k in 'sam', 'upn', 'email') { if (-not (Test-ITCoreSafeValue -Value $vars[$k] -Kind 'user')) { throw "The value of {$k} contains characters that are not allowed in a web request." } }

        $base = ([string]$Integration.baseUrl).TrimEnd('/')
        $headers = Get-ITCoreCustomHeaders -Definition $Integration
        $urlEncode = { param($v) [uri]::EscapeDataString($v) }

        $i = 0
        foreach ($step in @($Integration.offboarding.steps)) {
            $i++
            $label = if ($step.name) { [string]$step.name } else { "step $i" }
            $path = Expand-ITCoreTemplate -Text ([string]$step.path) -Vars $vars -Encoder $urlEncode
            $uriText = $base + $path
            if ($step.query) {
                $pairs = foreach ($q in $step.query.PSObject.Properties) {
                    [uri]::EscapeDataString($q.Name) + '=' + [uri]::EscapeDataString((Expand-ITCoreTemplate -Text ([string]$q.Value) -Vars $vars))
                }
                $uriText += '?' + ($pairs -join '&')
            }
            $uri = [Uri]$uriText
            if ($uri.Scheme -ne 'https' -or $uri.Host -ne ([Uri]$base).Host) { throw "Step '$label' would leave the configured host. Nothing was sent." }

            $body = $null
            if ($step.body) { $body = (Expand-ITCoreBody -Node $step.body -Vars $vars) | ConvertTo-Json -Depth 10 -Compress }

            $resp = Invoke-ITCoreHttp -Uri $uri.AbsoluteUri -Method ([string]$step.method).ToUpperInvariant() -Headers $headers -Body $body
            Write-ITCoreLog -Level INFO -Message "$($Integration.label) $label -> HTTP $($resp.StatusCode)"

            $expected = if ($step.expect) { @($step.expect | ForEach-Object { [int]$_ }) } else { @() }
            $ok = if ($expected.Count -gt 0) { $expected -contains $resp.StatusCode } else { $resp.StatusCode -ge 200 -and $resp.StatusCode -lt 300 }

            if (-not $ok) {
                if ($resp.StatusCode -eq 404 -and $step.onNotFound -eq 'skip') { $script:ITCoreCustomResult = 'Skipped'; return }
                throw "$($Integration.label): step '$label' failed with HTTP $($resp.StatusCode)."
            }

            $json = $null
            if ($resp.Content) { try { $json = $resp.Content | ConvertFrom-Json } catch { $json = $null } }

            if ($step.skipWhen) {
                $current = [string](Get-ITCoreJsonPathValue -Object $json -Path ([string]$step.skipWhen.path))
                if (@($step.skipWhen.values | ForEach-Object { [string]$_ }) -contains $current) {
                    Write-ITCoreLog -Level INFO -Message "$($Integration.label) $label -> skipped ($($step.skipWhen.path) = $current)"
                    $script:ITCoreCustomResult = 'Skipped'
                    return
                }
            }
            $item = $json
            if ($step.select) {
                $list = @(Get-ITCoreJsonPathValue -Object $json -Path ([string]$step.select.list))
                $list = @($list | Where-Object { $null -ne $_ })
                if ($list.Count -eq 0) {
                    if ($step.onNotFound -eq 'skip') { $script:ITCoreCustomResult = 'Skipped'; return }
                    throw "$($Integration.label): step '$label' found no matching user."
                }
                if ($list.Count -gt 1) { throw "$($Integration.label): step '$label' found $($list.Count) matching users. Nothing was changed." }
                $item = $list[0]
            }

            if ($step.saveAs) {
                foreach ($v in $step.saveAs.PSObject.Properties) {
                    $val = [string](Get-ITCoreJsonPathValue -Object $item -Path ([string]$v.Value))
                    if ([string]::IsNullOrEmpty($val)) { throw "$($Integration.label): step '$label' did not return '$($v.Value)'." }
                    if (-not (Test-ITCoreSafeValue -Value $val -Kind 'saved')) { throw "$($Integration.label): the value returned for '$($v.Name)' has unexpected characters. Nothing was sent." }
                    $vars[$v.Name] = $val
                }
            }
        }
    }
    return $script:ITCoreCustomResult
}
