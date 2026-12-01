# ITCore - naming rules for new employees: account name (sAMAccountName), e-mail address and UPN.
#
# Every organization names people differently, so the format is a pattern you choose in the configuration
# (onboarding.naming). The engine turns a full name into tokens, fills the patterns, checks that the result
# is free in the directory and offers the options to the administrator. Nothing here writes to Active Directory.
#
# Tokens:   {first} given name         {f} its initial        {middle} second given name   {m} its initial
#           {last}  first surname      {l} its initial        {last2}  second surname      {l2} its initial
#           {n}     a number (2, 3, ...) used only to break ties
#           {last:6} keeps at most 6 characters of the token
# Examples: {first}.{last} -> jane.doe     {f}{last} -> jdoe     {first}{l} -> janed     {last}.{first} -> doe.jane
#
# Limits that always apply (Microsoft and RFC 5321): sAMAccountName 20 characters; e-mail local part 64 characters,
# no leading, trailing or repeated dots.

$Global:ITCoreSamMaxLength = 20
$Global:ITCoreLocalPartMaxLength = 64

# Words that belong to the next word of a surname ("de la Cruz", "van der Berg").
$Global:ITCoreNameParticles = @('de', 'del', 'la', 'las', 'los', 'y', 'e', 'van', 'von', 'der', 'den', 'da', 'das', 'do', 'dos', 'di', 'du', 'le', 'el', 'al', 'bin', 'ibn', 'san', 'santa', 'st')

# Friendly names for the most common formats (what the studies call them) -> pattern.
$Global:ITCoreNameAliases = [ordered]@{
    'first.last'   = '{first}.{last}'
    'flast'        = '{f}{last}'
    'firstl'       = '{first}{l}'
    'first_last'   = '{first}_{last}'
    'first-last'   = '{first}-{last}'
    'firstlast'    = '{first}{last}'
    'f.last'       = '{f}.{last}'
    'last.first'   = '{last}.{first}'
    'lastf'        = '{last}{f}'
    'first'        = '{first}'
    'last'         = '{last}'
    'first.m.last' = '{first}.{m}.{last}'
    'fmlast'       = '{f}{m}{last}'
    'first.last2'  = '{first}.{last2}'
}

function ConvertTo-ITCoreAscii {
    <#
    .SYNOPSIS
    Removes accents and every character except letters and digits ("José" -> "Jose", "O'Brien" -> "OBrien").
    #>
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $decomposed = $Text.Normalize([Text.NormalizationForm]::FormD)
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $decomposed.ToCharArray()) {
        if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [Globalization.UnicodeCategory]::NonSpacingMark) { [void]$sb.Append($ch) }
    }
    return ($sb.ToString() -replace '[^A-Za-z0-9]', '')
}

# ---- reading the name --------------------------------------------------------------------------

function Join-ITCoreNameParticles {
    # ["Maria","de","la","Cruz"] -> ["Maria","de la Cruz"]
    param([string[]]$Words)
    $units = New-Object System.Collections.Generic.List[string]
    $pending = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $Words.Count; $i++) {
        $w = $Words[$i]
        $isLast = ($i -eq $Words.Count - 1)
        if (-not $isLast -and ($Global:ITCoreNameParticles -contains $w.ToLowerInvariant())) { $pending.Add($w.ToLowerInvariant()); continue }
        $pending.Add($w)
        $units.Add(($pending -join ' '))
        $pending.Clear()
    }
    if ($pending.Count -gt 0) { $units.Add(($pending -join ' ')) }
    return $units.ToArray()
}

function Split-ITCorePersonName {
    <#
    .SYNOPSIS
    Splits a typed full name into given names and surnames.
    Without a comma: 2 words = given + surname; 4 words = 2 given + 2 surnames; 3 words follow -ThreeWordNames
    ('surname2' = given + 2 surnames, usual in Spanish-speaking countries; 'middle' = given + middle + surname).
    With a comma the left side is the given names and the right side the surnames: "Maria Jose, de la Cruz Lopez".
    Words such as "de", "la", "van" are joined to the surname that follows them.
    #>
    param(
        [Parameter(Mandatory)][string]$FullName,
        [ValidateSet('surname2', 'middle')][string]$ThreeWordNames = 'surname2'
    )
    $text = ($FullName -replace '\s+', ' ').Trim()
    if ([string]::IsNullOrWhiteSpace($text)) { throw 'Type the full name of the employee.' }
    if ($text -notmatch "^[\p{L}\p{M}' .,\-]+$") { throw 'The name has characters that are not allowed. Use letters, spaces, apostrophes, hyphens and, at most, one comma.' }

    $explicit = $false
    if ($text.Contains(',')) {
        $sides = @($text -split ',')
        if ($sides.Count -ne 2 -or [string]::IsNullOrWhiteSpace($sides[0]) -or [string]::IsNullOrWhiteSpace($sides[1])) { throw 'Use one comma to separate the given names from the surnames: "Maria Jose, de la Cruz Lopez".' }
        $given = @(Join-ITCoreNameParticles -Words @($sides[0].Trim() -split ' '))
        $surname = @(Join-ITCoreNameParticles -Words @($sides[1].Trim() -split ' '))
        $explicit = $true
    }
    else {
        $units = @(Join-ITCoreNameParticles -Words @($text -split ' '))
        switch ($units.Count) {
            1 { throw 'Type at least a given name and a surname.' }
            2 { $given = @($units[0]); $surname = @($units[1]) }
            3 { if ($ThreeWordNames -eq 'middle') { $given = @($units[0], $units[1]); $surname = @($units[2]) } else { $given = @($units[0]); $surname = @($units[1], $units[2]) } }
            4 { $given = @($units[0], $units[1]); $surname = @($units[2], $units[3]) }
            default { throw 'More than four names: use a comma to separate the given names from the surnames: "Maria Jose, de la Cruz Lopez".' }
        }
    }
    if ($given.Count -gt 3 -or $surname.Count -gt 3) { throw 'Too many names. Up to three given names and three surnames are supported.' }

    [pscustomobject]@{
        Given       = $given
        Surname     = $surname
        GivenName   = ($given -join ' ')
        SurnameText = ($surname -join ' ')
        DisplayName = (($given -join ' ') + ' ' + ($surname -join ' '))
        Explicit    = $explicit
    }
}

function Get-ITCoreNameTokens {
    <#
    .SYNOPSIS
    The lowercase, accent-free pieces patterns can use. Pieces a person does not have (no second surname) are left out.
    #>
    param([Parameter(Mandatory)]$Person)
    $t = @{}
    $unit = { param($s) (ConvertTo-ITCoreAscii $s).ToLowerInvariant() }
    $t['first'] = & $unit $Person.Given[0]
    if ($Person.Given.Count -gt 1) { $t['middle'] = & $unit $Person.Given[1] }
    $t['last'] = & $unit $Person.Surname[0]
    if ($Person.Surname.Count -gt 1) { $t['last2'] = & $unit $Person.Surname[1] }
    if ([string]::IsNullOrEmpty($t['first']) -or [string]::IsNullOrEmpty($t['last'])) { throw 'The name has no letters that can be used in an account name. Use letters from the Latin alphabet.' }
    $t['f'] = $t['first'].Substring(0, 1); $t['l'] = $t['last'].Substring(0, 1)
    if ($t.ContainsKey('middle') -and $t['middle']) { $t['m'] = $t['middle'].Substring(0, 1) } else { $t.Remove('middle') }
    if ($t.ContainsKey('last2') -and $t['last2']) { $t['l2'] = $t['last2'].Substring(0, 1) } else { $t.Remove('last2') }
    return $t
}

# ---- patterns ----------------------------------------------------------------------------------

$script:ITCoreTokenRegex = '\{(first|middle|last|last2|f|m|l|l2|n)(?::(\d{1,2}))?\}'

function Resolve-ITCoreNamePattern {
    # Accepts an alias ("flast") or a pattern ("{f}{last}") and returns the pattern.
    param([Parameter(Mandatory)][string]$Format)
    $f = $Format.Trim()
    if ($Global:ITCoreNameAliases.Contains($f.ToLowerInvariant())) { return [string]$Global:ITCoreNameAliases[$f.ToLowerInvariant()] }
    return $f
}

function Test-ITCoreNamePattern {
    <#
    .SYNOPSIS
    Returns a list of problems with a pattern (empty = valid).
    #>
    param([Parameter(Mandatory)][string]$Pattern)
    $p = New-Object System.Collections.Generic.List[string]
    if ($Pattern -notmatch "^(?:$($script:ITCoreTokenRegex)|[a-z0-9._\-])+$") {
        $p.Add("'$Pattern' has characters or tokens that are not allowed. Tokens: {first} {f} {middle} {m} {last} {l} {last2} {l2} {n}; other characters: a-z 0-9 . _ -")
        return $p.ToArray()
    }
    $nameTokens = @([regex]::Matches($Pattern, $script:ITCoreTokenRegex) | Where-Object { $_.Groups[1].Value -ne 'n' })
    if ($nameTokens.Count -eq 0) { $p.Add("'$Pattern' needs at least one name token such as {first} or {last}") }
    if ($Pattern -match '^[._\-]|[._\-]$') { $p.Add("'$Pattern' must not start or end with '.', '_' or '-'") }
    if ($Pattern -match '[._\-]{2,}') { $p.Add("'$Pattern' must not repeat '.', '_' or '-'") }
    return $p.ToArray()
}

function Expand-ITCoreNamePattern {
    <#
    .SYNOPSIS
    Fills a pattern with the name tokens. Returns $null when the person lacks a token the pattern needs
    (for example {last2} with only one surname).
    #>
    param(
        [Parameter(Mandatory)][string]$Pattern,
        [Parameter(Mandatory)][hashtable]$Tokens,
        [int]$Counter = 0
    )
    $script:__missing = $false
    $text = [regex]::Replace($Pattern, $script:ITCoreTokenRegex, {
            param($m)
            $name = $m.Groups[1].Value
            if ($name -eq 'n') { if ($Counter -ge 2) { return [string]$Counter } else { $script:__missing = $true; return '' } }
            if (-not $Tokens.ContainsKey($name)) { $script:__missing = $true; return '' }
            $v = [string]$Tokens[$name]
            if ($m.Groups[2].Success) { $max = [int]$m.Groups[2].Value; if ($v.Length -gt $max) { $v = $v.Substring(0, $max) } }
            return $v
        })
    if ($script:__missing) { $script:__missing = $false; return $null }
    $text = ([regex]::Replace($text.ToLowerInvariant(), '([._\-])[._\-]+', '$1')).Trim('.', '_', '-')
    if ([string]::IsNullOrEmpty($text)) { return $null }
    if ($text.Length -gt $Global:ITCoreLocalPartMaxLength) { $text = $text.Substring(0, $Global:ITCoreLocalPartMaxLength).Trim('.', '_', '-') }
    return $text
}

function Limit-ITCoreSamName {
    # Fits a name into the 20 characters AD allows for sAMAccountName, leaving room for a numeric suffix.
    param([Parameter(Mandatory)][string]$Name, [string]$Suffix = '')
    $room = $Global:ITCoreSamMaxLength - $Suffix.Length
    $base = $Name
    if ($base.Length -gt $room) { $base = $base.Substring(0, $room) }
    return ($base.Trim('.', '-') + $Suffix)
}

# ---- directory checks (isolated so the rules can be tested without a domain) -----------------------

function Get-ITCoreIdentityConflict {
    <#
    .SYNOPSIS
    Why an e-mail address or UPN cannot be used: '' when it is free, otherwise a short reason.
    Checks mail, UPN and the SMTP proxy addresses.
    #>
    param([Parameter(Mandatory)][string]$Mail, [Parameter(Mandatory)][string]$Upn)
    $proxy = "*:$Mail"
    $found = @(Get-ADUser -Filter { (mail -eq $Mail) -or (UserPrincipalName -eq $Upn) -or (proxyAddresses -like $proxy) } -Properties mail, proxyAddresses -ErrorAction Stop | Where-Object { $_ })
    if ($found.Count -eq 0) { return '' }
    $u = $found[0]
    if ([string]$u.UserPrincipalName -eq $Upn) { return "user name in use by $($u.SamAccountName)" }
    return "e-mail in use by $($u.SamAccountName)"
}

function Test-ITCoreSamTaken { param([string]$Sam) $null -ne (@(Get-ADUser -Filter { SamAccountName -eq $Sam } -ErrorAction Stop | Where-Object { $_ }) | Select-Object -First 1) }

function Resolve-ITCoreSamName {
    # First free account name: the base, then base2, base3... (always within 20 characters).
    param([Parameter(Mandatory)][string]$Base)
    $sam = Limit-ITCoreSamName -Name $Base
    if (-not (Test-ITCoreSamTaken -Sam $sam)) { return $sam }
    for ($i = 2; $i -le 99; $i++) {
        $try = Limit-ITCoreSamName -Name $Base -Suffix ([string]$i)
        if (-not (Test-ITCoreSamTaken -Sam $try)) { return $try }
    }
    throw "No free account name could be found for '$Base'."
}

# ---- configuration -----------------------------------------------------------------------------

function Get-ITCoreNamingSettings {
    <#
    .SYNOPSIS
    The naming settings with their defaults applied. Reads onboarding.naming of the configuration.
    #>
    param($Config = $Global:Config)
    $n = $Config.onboarding.naming
    $options = @(); if ($n.options) { $options = @($n.options | ForEach-Object { Resolve-ITCoreNamePattern ([string]$_) }) }
    if ($options.Count -eq 0) { $options = @('{first}.{last}') }
    $fallbacks = @(); if ($null -ne $n.fallbacks) { $fallbacks = @($n.fallbacks | ForEach-Object { Resolve-ITCoreNamePattern ([string]$_) }) } else { $fallbacks = @('{first}.{m}.{last}', '{first}.{last2}') }
    $emailDomain = [string]$Config.domain.emailDomain
    $mailDomain = if ($n.mailDomain) { [string]$n.mailDomain } else { $emailDomain }
    [pscustomobject]@{
        Options        = $options
        Fallbacks      = $fallbacks
        Sam            = $(if ($n.sam -and [string]$n.sam -ne 'same') { Resolve-ITCoreNamePattern ([string]$n.sam) } else { 'same' })
        MailDomain     = $mailDomain
        UpnSuffix      = $(if ($n.upnSuffix) { [string]$n.upnSuffix } else { $mailDomain })
        UpnFrom        = $(if ($n.upnFrom -eq 'sam') { 'sam' } else { 'mail' })
        ThreeWordNames = $(if ($n.threeWordNames -eq 'middle') { 'middle' } else { 'surname2' })
    }
}

function Test-ITCoreNamingConfig {
    # Problems in onboarding.naming (empty = valid). Used by the configuration validator.
    param($Naming)
    $p = New-Object System.Collections.Generic.List[string]
    if ($null -eq $Naming) { return $p.ToArray() }
    foreach ($list in 'options', 'fallbacks') {
        foreach ($f in @($Naming.$list)) {
            if ([string]::IsNullOrWhiteSpace([string]$f)) { $p.Add("onboarding.naming.$list has an empty entry"); continue }
            foreach ($issue in (Test-ITCoreNamePattern -Pattern (Resolve-ITCoreNamePattern ([string]$f)))) { $p.Add("onboarding.naming.${list}: $issue") }
        }
    }
    if ($Naming.sam -and [string]$Naming.sam -ne 'same') {
        foreach ($issue in (Test-ITCoreNamePattern -Pattern (Resolve-ITCoreNamePattern ([string]$Naming.sam)))) { $p.Add("onboarding.naming.sam: $issue") }
    }
    if ($Naming.threeWordNames -and @('surname2', 'middle') -notcontains [string]$Naming.threeWordNames) { $p.Add("onboarding.naming.threeWordNames must be 'surname2' or 'middle'") }
    if ($Naming.upnFrom -and @('mail', 'sam') -notcontains [string]$Naming.upnFrom) { $p.Add("onboarding.naming.upnFrom must be 'mail' or 'sam'") }
    foreach ($d in 'mailDomain', 'upnSuffix') {
        if ($Naming.$d -and [string]$Naming.$d -notmatch '^[A-Za-z0-9]([A-Za-z0-9.\-]*[A-Za-z0-9])?\.[A-Za-z]{2,}$') { $p.Add("onboarding.naming.$d is not a valid domain name") }
    }
    return $p.ToArray()
}

# ---- the options offered to the administrator --------------------------------------------------------

function Get-ITCoreNameOptions {
    <#
    .SYNOPSIS
    The accounts that could be created for a person. Each option has: Label, Kind (option | alternative), Available,
    Reason, Pattern, Sam, Mail, Upn, GivenName, Surname, DisplayName, Name.
    The configured formats are always listed (even when taken, with the reason). Alternatives (fallbacks, then the
    formats with a number) are added only when no configured format is free.
    #>
    param(
        [Parameter(Mandatory)][string]$FullName,
        $Settings = (Get-ITCoreNamingSettings)
    )
    $person = Split-ITCorePersonName -FullName $FullName -ThreeWordNames $Settings.ThreeWordNames
    $tokens = Get-ITCoreNameTokens -Person $person
    $results = New-Object System.Collections.Generic.List[object]
    $seen = @{}

    $build = {
        param([string]$Pattern, [string]$Kind, [int]$Counter)
        $local = Expand-ITCoreNamePattern -Pattern $Pattern -Tokens $tokens -Counter $Counter
        if ($null -eq $local) { return $null }
        $mail = "$local@$($Settings.MailDomain)"
        if ($seen.ContainsKey($mail)) { return $null }
        $seen[$mail] = $true

        $samBase = if ($Settings.Sam -eq 'same') { $local } else { Expand-ITCoreNamePattern -Pattern $Settings.Sam -Tokens $tokens -Counter $Counter }
        if ($null -eq $samBase) { return $null }
        $upnLocal = if ($Settings.UpnFrom -eq 'sam') { Limit-ITCoreSamName -Name $samBase } else { $local }
        $upn = "$upnLocal@$($Settings.UpnSuffix)"
        $reason = Get-ITCoreIdentityConflict -Mail $mail -Upn $upn
        [pscustomobject]@{
            Label       = $mail
            Kind        = $Kind
            Available   = [string]::IsNullOrEmpty($reason)
            Reason      = $reason
            Pattern     = $Pattern
            Sam         = $null
            SamBase     = $samBase
            Mail        = $mail
            Upn         = $upn
            GivenName   = $person.GivenName
            Surname     = $person.SurnameText
            DisplayName = $person.DisplayName
            Name        = $person.DisplayName
        }
    }

    foreach ($pattern in $Settings.Options) {
        $o = & $build $pattern 'option' 0
        if ($o) { $results.Add($o) }
    }
    if (-not @($results | Where-Object { $_.Available })) {
        $alternatives = New-Object System.Collections.Generic.List[string]
        foreach ($f in $Settings.Fallbacks) { $alternatives.Add($f) }
        foreach ($o in $Settings.Options) { if ($o -notmatch '\{n') { $alternatives.Add($o + '{n}') } }
        foreach ($pattern in $alternatives) {
            $counters = if ($pattern -match '\{n') { 2..9 } else { 0 }
            foreach ($c in $counters) {
                $o = & $build $pattern 'alternative' $c
                if ($o) { $results.Add($o); if ($o.Available) { break } }
            }
        }
    }

    # The account name is only resolved for the options that can be used (it may add a number when it is taken).
    foreach ($o in $results) {
        if ($o.Available) { $o.Sam = Resolve-ITCoreSamName -Base $o.SamBase }
        else { $o.Sam = Limit-ITCoreSamName -Name $o.SamBase }
    }
    return $results.ToArray()
}
