#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    . (Join-Path $script:Root 'src\AD\Naming.ps1')
    Set-Item -Path 'function:global:Get-ADUser' -Value { param($Filter, $Properties) }

    function script:Settings([hashtable]$over = @{}) {
        $s = [ordered]@{ Options = @('{first}.{last}'); Fallbacks = @('{first}.{m}.{last}', '{first}.{last2}'); Sam = 'same'
            MailDomain = 'acme.org'; UpnSuffix = 'acme.org'; UpnFrom = 'mail'; ThreeWordNames = 'surname2' }
        foreach ($k in $over.Keys) { $s[$k] = $over[$k] }
        [pscustomobject]$s
    }
    function script:Person([string]$name, [string]$three = 'surname2') { Split-ITCorePersonName -FullName $name -ThreeWordNames $three }
    function script:Local([string]$pattern, [string]$name, [int]$n = 0, [string]$three = 'surname2') {
        Expand-ITCoreNamePattern -Pattern $pattern -Tokens (Get-ITCoreNameTokens -Person (Person $name $three)) -Counter $n
    }
}

Describe 'ConvertTo-ITCoreAscii' {
    It 'removes accents, apostrophes, hyphens and spaces' {
        ConvertTo-ITCoreAscii 'José' | Should -Be 'Jose'
        ConvertTo-ITCoreAscii 'Ñandú' | Should -Be 'Nandu'
        ConvertTo-ITCoreAscii "O'Brien" | Should -Be 'OBrien'
        ConvertTo-ITCoreAscii 'Mary-Jane' | Should -Be 'MaryJane'
        ConvertTo-ITCoreAscii 'de la Cruz' | Should -Be 'delaCruz'
        ConvertTo-ITCoreAscii '' | Should -Be ''
    }
}

Describe 'Split-ITCorePersonName' {
    It 'two words: given name and surname' {
        $p = Person 'Jane Doe'
        $p.GivenName | Should -Be 'Jane'; $p.SurnameText | Should -Be 'Doe'; $p.DisplayName | Should -Be 'Jane Doe'
    }
    It 'three words: given + two surnames by default (Spanish-speaking convention)' {
        $p = Person 'Juan Perez Lopez'
        $p.Given.Count | Should -Be 1; $p.Surname.Count | Should -Be 2
        $p.SurnameText | Should -Be 'Perez Lopez'
    }
    It 'three words can mean given + middle + surname' {
        $p = Person 'John Michael Smith' 'middle'
        $p.Given.Count | Should -Be 2; $p.Surname.Count | Should -Be 1
        $p.GivenName | Should -Be 'John Michael'
    }
    It 'four words: two given names and two surnames' {
        $p = Person 'Juan Carlos Perez Lopez'
        $p.GivenName | Should -Be 'Juan Carlos'; $p.SurnameText | Should -Be 'Perez Lopez'
    }
    It 'a comma states the split explicitly' {
        $p = Person 'Maria Jose, Garcia'
        $p.GivenName | Should -Be 'Maria Jose'; $p.SurnameText | Should -Be 'Garcia'; $p.Explicit | Should -BeTrue
        $q = Person 'Ana, Perez Lopez Torres'
        $q.Surname.Count | Should -Be 3
    }
    It 'joins particles to the surname that follows them' {
        $p = Person 'Maria, de la Cruz Lopez'
        $p.Surname.Count | Should -Be 2
        $p.Surname[0] | Should -Be 'de la Cruz'
        $q = Person 'Jan van der Berg'
        $q.SurnameText | Should -Be 'van der Berg'
        (Person 'Jose de la Cruz').Surname[0] | Should -Be 'de la Cruz'
    }
    It 'rejects single names, too many words, bad commas and unsafe characters' {
        { Person 'Madonna' } | Should -Throw '*given name and a surname*'
        { Person 'a b c d e' } | Should -Throw '*comma*'
        { Person 'Ana,, Perez' } | Should -Throw
        { Person 'Ana, ' } | Should -Throw '*comma*'
        { Person 'Ana, Perez, Lopez' } | Should -Throw '*comma*'
        { Person 'Ana; Perez' } | Should -Throw '*not allowed*'
        { Person 'Ana $(Get-Date)' } | Should -Throw '*not allowed*'
        { Person '' } | Should -Throw
    }
    It 'collapses repeated spaces' {
        (Person "  Jane    Doe ").DisplayName | Should -Be 'Jane Doe'
    }
}

Describe 'Name patterns' {
    It 'the common formats from the studies' {
        Local '{first}.{last}' 'Jane Doe' | Should -Be 'jane.doe'
        Local '{f}{last}' 'Jane Doe' | Should -Be 'jdoe'
        Local '{first}{l}' 'Jane Doe' | Should -Be 'janed'
        Local '{first}_{last}' 'Jane Doe' | Should -Be 'jane_doe'
        Local '{first}-{last}' 'Jane Doe' | Should -Be 'jane-doe'
        Local '{first}{last}' 'Jane Doe' | Should -Be 'janedoe'
        Local '{f}.{last}' 'Jane Doe' | Should -Be 'j.doe'
        Local '{last}.{first}' 'Jane Doe' | Should -Be 'doe.jane'
        Local '{last}{f}' 'Jane Doe' | Should -Be 'doej'
        Local '{first}' 'Jane Doe' | Should -Be 'jane'
    }
    It 'every alias resolves to a valid pattern' {
        foreach ($k in $Global:ITCoreNameAliases.Keys) {
            Test-ITCoreNamePattern -Pattern (Resolve-ITCoreNamePattern $k) | Should -BeNullOrEmpty -Because $k
        }
    }
    It 'resolves aliases without caring about case and leaves real patterns alone' {
        Resolve-ITCoreNamePattern 'FLast' | Should -Be '{f}{last}'
        Resolve-ITCoreNamePattern '{first}.{last}' | Should -Be '{first}.{last}'
    }
    It 'uses the middle name and the second surname when the person has them' {
        Local '{first}.{m}.{last}' 'John Michael Smith' 0 'middle' | Should -Be 'john.m.smith'
        Local '{first}.{last2}' 'Juan Perez Lopez' | Should -Be 'juan.lopez'
        Local '{f}{m}{last}' 'John Michael Smith' 0 'middle' | Should -Be 'jmsmith'
        Local '{first}{l}{l2}' 'Juan Perez Lopez' | Should -Be 'juanpl'
    }
    It 'returns null when the person lacks a token the pattern needs' {
        Local '{first}.{last2}' 'Jane Doe' | Should -BeNullOrEmpty
        Local '{first}.{m}.{last}' 'Jane Doe' | Should -BeNullOrEmpty
    }
    It 'keeps only N characters of a token' {
        Local '{f}{last:6}' 'Jane Wolfeschlegelstein' | Should -Be 'jwolfes'
        Local '{first:3}.{last}' 'Jane Doe' | Should -Be 'jan.doe'
    }
    It 'removes accents and symbols from the result' {
        Local '{first}.{last}' 'José Pérez' | Should -Be 'jose.perez'
        Local '{first}.{last}' "Sean O'Brien" | Should -Be 'sean.obrien'
        Local '{first}.{last}' 'Jean Pierre, de la Fontaine' | Should -Be 'jean.delafontaine'
    }
    It 'adds a number only when asked and only from 2 up' {
        Local '{first}.{last}{n}' 'Jane Doe' 2 | Should -Be 'jane.doe2'
        Local '{first}.{last}{n}' 'Jane Doe' 0 | Should -BeNullOrEmpty
        Local '{first}.{last}{n}' 'Jane Doe' 1 | Should -BeNullOrEmpty
    }
    It 'never leaves repeated or edge separators and respects the 64-character local part' {
        $long = 'a' * 40
        $r = Local '{first}.{last}' "$long $long"
        $r.Length | Should -BeLessOrEqual 64
        $r | Should -Not -Match '\.$'
    }
    It 'rejects patterns that could build bad addresses' {
        Test-ITCoreNamePattern -Pattern '{first}..{last}' | Should -Not -BeNullOrEmpty
        Test-ITCoreNamePattern -Pattern '.{first}' | Should -Not -BeNullOrEmpty
        Test-ITCoreNamePattern -Pattern '{first}.' | Should -Not -BeNullOrEmpty
        Test-ITCoreNamePattern -Pattern '{first} {last}' | Should -Not -BeNullOrEmpty
        Test-ITCoreNamePattern -Pattern '{first}@{last}' | Should -Not -BeNullOrEmpty
        Test-ITCoreNamePattern -Pattern '{nope}.{last}' | Should -Not -BeNullOrEmpty
        Test-ITCoreNamePattern -Pattern 'static' | Should -Not -BeNullOrEmpty
        Test-ITCoreNamePattern -Pattern '{n}' | Should -Not -BeNullOrEmpty
        Test-ITCoreNamePattern -Pattern '{first}.{last}' | Should -BeNullOrEmpty
        Test-ITCoreNamePattern -Pattern '{f}{last:7}{n}' | Should -BeNullOrEmpty
    }
}

Describe 'Account name length' {
    It 'fits 20 characters and leaves room for a number' {
        (Limit-ITCoreSamName -Name 'abcdefghijklmnopqrstuvwxyz').Length | Should -Be 20
        Limit-ITCoreSamName -Name 'abcdefghijklmnopqrstuvwxyz' -Suffix '2' | Should -Be 'abcdefghijklmnopqrs2'
        Limit-ITCoreSamName -Name 'jane.doe' -Suffix '3' | Should -Be 'jane.doe3'
    }
    It 'does not end with a dot after cutting' {
        Limit-ITCoreSamName -Name 'abcdefghijklmnopqrs.tuv' | Should -Be 'abcdefghijklmnopqrs'
    }
}

Describe 'Naming settings from the configuration' {
    It 'applies defaults' {
        $cfg = [pscustomobject]@{ domain = [pscustomobject]@{ emailDomain = 'acme.org' }; onboarding = [pscustomobject]@{} }
        $s = Get-ITCoreNamingSettings -Config $cfg
        $s.Options | Should -Be '{first}.{last}'
        $s.Sam | Should -Be 'same'; $s.MailDomain | Should -Be 'acme.org'; $s.UpnSuffix | Should -Be 'acme.org'; $s.UpnFrom | Should -Be 'mail'; $s.ThreeWordNames | Should -Be 'surname2'
    }
    It 'reads aliases, a separate account-name pattern and different domains' {
        $cfg = [pscustomobject]@{ domain = [pscustomobject]@{ emailDomain = 'acme.org' }; onboarding = [pscustomobject]@{ naming = [pscustomobject]@{
                    options = @('first.last', 'flast'); fallbacks = @(); sam = 'flast'; mailDomain = 'acme.com'; upnSuffix = 'corp.acme.local'; upnFrom = 'sam'; threeWordNames = 'middle' } } }
        $s = Get-ITCoreNamingSettings -Config $cfg
        ($s.Options -join ',') | Should -Be '{first}.{last},{f}{last}'
        @($s.Fallbacks).Count | Should -Be 0
        $s.Sam | Should -Be '{f}{last}'; $s.MailDomain | Should -Be 'acme.com'; $s.UpnSuffix | Should -Be 'corp.acme.local'; $s.UpnFrom | Should -Be 'sam'; $s.ThreeWordNames | Should -Be 'middle'
    }
    It 'validates the section' {
        Test-ITCoreNamingConfig $null | Should -BeNullOrEmpty
        Test-ITCoreNamingConfig ([pscustomobject]@{ options = @('first.last', 'flast'); fallbacks = @('first.last2') }) | Should -BeNullOrEmpty
        (Test-ITCoreNamingConfig ([pscustomobject]@{ options = @('{first} {last}') })) -join ' ' | Should -Match 'not allowed'
        (Test-ITCoreNamingConfig ([pscustomobject]@{ options = @('') })) -join ' ' | Should -Match 'empty entry'
        (Test-ITCoreNamingConfig ([pscustomobject]@{ sam = '{x}' })) -join ' ' | Should -Match 'naming.sam'
        (Test-ITCoreNamingConfig ([pscustomobject]@{ threeWordNames = 'weird' })) -join ' ' | Should -Match 'threeWordNames'
        (Test-ITCoreNamingConfig ([pscustomobject]@{ upnFrom = 'x' })) -join ' ' | Should -Match 'upnFrom'
        (Test-ITCoreNamingConfig ([pscustomobject]@{ mailDomain = 'not a domain' })) -join ' ' | Should -Match 'valid domain'
    }
}

Describe 'Get-ITCoreNameOptions' {
    BeforeEach {
        $script:takenMail = @(); $script:takenSam = @()
        Mock Get-ITCoreIdentityConflict { if ($script:takenMail -contains $Mail) { "e-mail in use by someone" } else { '' } }
        Mock Test-ITCoreSamTaken { $script:takenSam -contains $Sam }
    }

    It 'offers every configured format with its address' {
        $o = @(Get-ITCoreNameOptions -FullName 'Jane Doe' -Settings (Settings @{ Options = @('{first}.{last}', '{f}{last}', '{first}{l}') }))
        ($o.Mail -join ',') | Should -Be 'jane.doe@acme.org,jdoe@acme.org,janed@acme.org'
        ($o.Available | Select-Object -Unique) | Should -BeTrue
        $o[0].Sam | Should -Be 'jane.doe'; $o[1].Sam | Should -Be 'jdoe'
        $o[0].DisplayName | Should -Be 'Jane Doe'; $o[0].Kind | Should -Be 'option'
    }

    It 'keeps a taken format in the list, marked, while others are free' {
        $script:takenMail = @('jane.doe@acme.org')
        $o = @(Get-ITCoreNameOptions -FullName 'Jane Doe' -Settings (Settings @{ Options = @('{first}.{last}', '{f}{last}') }))
        $o.Count | Should -Be 2
        $o[0].Available | Should -BeFalse; $o[0].Reason | Should -Match 'in use'
        $o[1].Available | Should -BeTrue
    }

    It 'offers alternatives only when every configured format is taken' {
        $script:takenMail = @('jane.doe@acme.org')
        $o = @(Get-ITCoreNameOptions -FullName 'John Michael Smith' -Settings (Settings @{ ThreeWordNames = 'middle' }))
        @($o | Where-Object Kind -eq 'option').Count | Should -Be 1
        $script:takenMail = @('john.smith@acme.org')
        $o = @(Get-ITCoreNameOptions -FullName 'John Michael Smith' -Settings (Settings @{ ThreeWordNames = 'middle' }))
        $alt = @($o | Where-Object Kind -eq 'alternative')
        $alt.Count | Should -BeGreaterThan 0
        $alt[0].Mail | Should -Be 'john.m.smith@acme.org'
        $alt[0].Available | Should -BeTrue
    }

    It 'uses a number as the last resort and stops at the first free one' {
        $script:takenMail = @('jane.doe@acme.org', 'jane.doe2@acme.org')
        $o = @(Get-ITCoreNameOptions -FullName 'Jane Doe' -Settings (Settings @{ Fallbacks = @() }))
        $free = @($o | Where-Object Available)
        $free.Count | Should -Be 1
        $free[0].Mail | Should -Be 'jane.doe3@acme.org'
    }

    It 'skips alternatives the person cannot have' {
        $script:takenMail = @('jane.doe@acme.org')
        $o = @(Get-ITCoreNameOptions -FullName 'Jane Doe' -Settings (Settings))
        ($o.Mail -join ',') | Should -Not -Match 'last2'
        ($o | Where-Object Available | Select-Object -First 1).Mail | Should -Be 'jane.doe2@acme.org'
    }

    It 'gives an account name that is free and within 20 characters' {
        $script:takenSam = @('jane.doe', 'jane.doe2')
        $o = @(Get-ITCoreNameOptions -FullName 'Jane Doe' -Settings (Settings))
        $o[0].Available | Should -BeTrue
        $o[0].Sam | Should -Be 'jane.doe3'
        $long = @(Get-ITCoreNameOptions -FullName 'Maximiliano Wolfeschlegelstein' -Settings (Settings))
        $long[0].Sam.Length | Should -BeLessOrEqual 20
        $long[0].Mail | Should -Be 'maximiliano.wolfeschlegelstein@acme.org'
    }

    It 'builds the account name from its own pattern when configured' {
        $o = @(Get-ITCoreNameOptions -FullName 'Jane Doe' -Settings (Settings @{ Sam = '{f}{last}' }))
        $o[0].Mail | Should -Be 'jane.doe@acme.org'
        $o[0].Sam | Should -Be 'jdoe'
        $o[0].Upn | Should -Be 'jane.doe@acme.org'
    }

    It 'builds the UPN from the account name with its own suffix when asked' {
        $o = @(Get-ITCoreNameOptions -FullName 'Jane Doe' -Settings (Settings @{ Sam = '{f}{last}'; UpnFrom = 'sam'; UpnSuffix = 'corp.acme.local' }))
        $o[0].Upn | Should -Be 'jdoe@corp.acme.local'
        $o[0].Mail | Should -Be 'jane.doe@acme.org'
    }

    It 'handles a Spanish name with two surnames and accents' {
        $o = @(Get-ITCoreNameOptions -FullName 'María José, de la Cruz López' -Settings (Settings @{ Options = @('{first}.{last}', '{f}{last}', '{first}.{last2}') }))
        ($o.Mail -join ',') | Should -Be 'maria.delacruz@acme.org,mdelacruz@acme.org,maria.lopez@acme.org'
        $o[0].GivenName | Should -Be 'María José'
        $o[0].Surname | Should -Be 'de la Cruz López'
    }

    It 'asks the directory about the mail address, UPN and proxy addresses' {
        Get-ITCoreNameOptions -FullName 'Jane Doe' -Settings (Settings) | Out-Null
        Should -Invoke Get-ITCoreIdentityConflict -Times 1 -Exactly -ParameterFilter { $Mail -eq 'jane.doe@acme.org' -and $Upn -eq 'jane.doe@acme.org' }
    }
}

Describe 'Get-ITCoreIdentityConflict' {
    It 'is empty when nothing matches and names the owner when something does' {
        Mock Get-ADUser { $null }
        Get-ITCoreIdentityConflict -Mail 'a@acme.org' -Upn 'a@acme.org' | Should -Be ''
        Mock Get-ADUser { [pscustomobject]@{ SamAccountName = 'owner'; UserPrincipalName = 'a@acme.org' } }
        Get-ITCoreIdentityConflict -Mail 'a@acme.org' -Upn 'a@acme.org' | Should -Match 'user name in use by owner'
        Mock Get-ADUser { [pscustomobject]@{ SamAccountName = 'owner'; UserPrincipalName = 'other@acme.org' } }
        Get-ITCoreIdentityConflict -Mail 'a@acme.org' -Upn 'a@acme.org' | Should -Match 'e-mail in use by owner'
    }
}
