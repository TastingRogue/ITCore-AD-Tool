#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = Join-Path $env:TEMP ("itcore-test-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path (Join-Path $Global:ITCoreRoot 'infos') -Force | Out-Null
    foreach ($f in 'Core\Logging.ps1', 'Core\Auth.ps1', 'Core\Config.ps1', 'AD\Actions.ps1', 'Integrations\Custom.ps1', 'Integrations\M365.ps1') {
        . (Join-Path $script:Root "src\$f")
    }
    foreach ($name in 'Get-MgContext', 'Connect-MgGraph', 'Get-MgSubscribedSku', 'Get-MgUser', 'Update-MgUser', 'Set-MgUserLicense') {
        Set-Item -Path "function:global:$name" -Value { param($UserId, $Filter, $Property, $Top, [switch]$All, $Scopes, [switch]$NoWelcome, $UsageLocation, $AddLicenses, $RemoveLicenses) }
    }

    function script:New-Okta {
        (Get-Content (Join-Path $script:Root 'config\integrations\okta.json') -Raw).Replace('CHANGE-ME:baseUrl', 'https://acme.okta.com') | ConvertFrom-Json | ForEach-Object { $_.integration }
    }
    function script:New-Resp([int]$code, $obj) { [pscustomobject]@{ StatusCode = $code; Content = $(if ($null -ne $obj) { $obj | ConvertTo-Json -Depth 8 -Compress } else { '' }) } }
}

AfterAll { Remove-Item -LiteralPath $Global:ITCoreRoot -Recurse -Force -ErrorAction SilentlyContinue }


Describe 'Integration templates' {
    BeforeEach {
        $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false
        $Global:Config = [pscustomobject]@{ integrations = [pscustomobject]@{ office365 = [pscustomobject]@{ enabled = $true; usageLocations = @([pscustomobject]@{ officePrefix = 'MX'; usageLocation = 'MX' }) }; custom = @() } }
    }
    It 'every shipped template is valid once its prompts are answered' {
        foreach ($file in Get-ChildItem (Join-Path $script:Root 'config\integrations') -Filter *.json) {
            $p = Get-Content $file.FullName -Raw | ConvertFrom-Json
            $json = $p.integration | ConvertTo-Json -Depth 20
            foreach ($pr in @($p.prompts)) { $json = $json.Replace("CHANGE-ME:$($pr.key)", $(if ($pr.key -eq 'baseUrl') { 'https://example.com' } else { 'acme' })) }
            $problems = Test-ITCoreCustomIntegration -Definition ($json | ConvertFrom-Json)
            $problems | Should -BeNullOrEmpty -Because $file.Name
        }
    }
    It 'rejects a template that still has CHANGE-ME' {
        $raw = (Get-Content (Join-Path $script:Root 'config\integrations\okta.json') -Raw | ConvertFrom-Json).integration
        (Test-ITCoreCustomIntegration -Definition $raw) -join ' ' | Should -Match 'CHANGE-ME'
    }
}

Describe 'Custom integration validation' {
    BeforeEach {
        $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false
        $Global:Config = [pscustomobject]@{ integrations = [pscustomobject]@{ office365 = [pscustomobject]@{ enabled = $true; usageLocations = @([pscustomobject]@{ officePrefix = 'MX'; usageLocation = 'MX' }) }; custom = @() } }
    }
    It 'rejects http, credentials in the URL, and bad ids' {
        $d = New-Okta; $d.baseUrl = 'http://acme.okta.com'
        (Test-ITCoreCustomIntegration $d) -join ' ' | Should -Match 'https'
        $d = New-Okta; $d.baseUrl = 'https://user:pw@acme.okta.com'
        (Test-ITCoreCustomIntegration $d) -join ' ' | Should -Match 'credentials'
        $d = New-Okta; $d.id = 'Bad ID!'
        (Test-ITCoreCustomIntegration $d) -join ' ' | Should -Match 'id must be'
    }
    It 'rejects header injection, path tricks and unknown methods' {
        $d = New-Okta; $d.headers.Accept = "x`r`nX-Evil: 1"
        (Test-ITCoreCustomIntegration $d) -join ' ' | Should -Match 'line break'
        $d = New-Okta; $d.offboarding.steps[0].path = '//evil.example/x'
        (Test-ITCoreCustomIntegration $d) -join ' ' | Should -Match "must not contain"
        $d = New-Okta; $d.offboarding.steps[0].path = '/api/../admin'
        (Test-ITCoreCustomIntegration $d) -join ' ' | Should -Match "must not contain"
        $d = New-Okta; $d.offboarding.steps[0].method = 'TRACE'
        (Test-ITCoreCustomIntegration $d) -join ' ' | Should -Match 'method must be'
    }
    It 'rejects placeholders that no earlier step defines' {
        $d = New-Okta; $d.offboarding.steps[1].path = '/api/v1/users/{nope}/lifecycle/deactivate'
        (Test-ITCoreCustomIntegration $d) -join ' ' | Should -Match '\{nope\}'
        $d = New-Okta; $d.offboarding.steps[0].path = '/api/v1/users/{id}'
        (Test-ITCoreCustomIntegration $d) -join ' ' | Should -Match '\{id\}'
    }
    It 'is also checked when loading the whole configuration' {
        $c = Get-Content (Join-Path $script:Root 'config\itcore.config.example.json') -Raw | ConvertFrom-Json
        $c.domain.baseDn = 'DC=ad,DC=acme,DC=org'
        foreach ($k in 'employees', 'disabledEmployees', 'computers', 'disabledComputers') { $c.ou.$k = "OU=$k,DC=ad,DC=acme,DC=org" }
        $bad = New-Okta; $bad.baseUrl = 'http://insecure'
        $c.integrations | Add-Member -NotePropertyName custom -NotePropertyValue @($bad) -Force
        (Test-ITCoreConfig $c) -join ' ' | Should -Match 'https'
    }
}

Describe 'Custom offboarding engine' {
    BeforeEach {
        $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false
        $Global:Config = [pscustomobject]@{ integrations = [pscustomobject]@{ office365 = [pscustomobject]@{ enabled = $true; usageLocations = @() }; custom = @() } }
        Mock Get-ITCoreSecret { 'tok123' }
        Mock Invoke-ITCoreHttp {}
    }

    It 'finds the user, then deactivates by the id it found (Okta preset)' {
        Mock Invoke-ITCoreHttp -ParameterFilter { $Method -eq 'GET' } { New-Resp 200 @{ id = '00u1abc'; status = 'ACTIVE' } }
        Mock Invoke-ITCoreHttp -ParameterFilter { $Method -eq 'POST' } { New-Resp 200 $null }
        $r = Invoke-ITCoreCustomOffboarding -Integration (New-Okta) -Sam 'jane.doe' -Upn 'jane.doe@acme.org'
        $r | Should -Be 'Done'
        Should -Invoke Invoke-ITCoreHttp -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' -and $Uri -eq 'https://acme.okta.com/api/v1/users/jane.doe%40acme.org' -and $Headers.Authorization -eq 'SSWS tok123' }
        Should -Invoke Invoke-ITCoreHttp -Times 1 -Exactly -ParameterFilter { $Method -eq 'POST' -and $Uri -eq 'https://acme.okta.com/api/v1/users/00u1abc/lifecycle/deactivate?sendEmail=false' }
    }

    It 'skips (and never sends the destructive call) when the user is already deprovisioned' {
        Mock Invoke-ITCoreHttp -ParameterFilter { $Method -eq 'GET' } { New-Resp 200 @{ id = '00u1abc'; status = 'DEPROVISIONED' } }
        $r = Invoke-ITCoreCustomOffboarding -Integration (New-Okta) -Sam 'jane.doe' -Upn 'jane.doe@acme.org'
        $r | Should -Be 'Skipped'
        Should -Invoke Invoke-ITCoreHttp -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }
    }

    It 'skips when the service answers 404 and onNotFound is skip' {
        Mock Invoke-ITCoreHttp { New-Resp 404 @{ errorCode = 'E0000007' } }
        (Invoke-ITCoreCustomOffboarding -Integration (New-Okta) -Sam 'ghost' -Upn 'ghost@acme.org') | Should -Be 'Skipped'
        Should -Invoke Invoke-ITCoreHttp -Times 1 -Exactly
    }

    It 'fails on an unexpected status and does not continue to the next step' {
        Mock Invoke-ITCoreHttp { New-Resp 401 @{ errorCode = 'E0000011' } }
        { Invoke-ITCoreCustomOffboarding -Integration (New-Okta) -Sam 'jane.doe' -Upn 'jane.doe@acme.org' } | Should -Throw '*HTTP 401*'
        Should -Invoke Invoke-ITCoreHttp -Times 1 -Exactly
    }

    It 'never changes anything when a lookup returns more than one match, and skips when it returns none' {
        $red = (Get-Content (Join-Path $script:Root 'config\integrations\redmine.json') -Raw).Replace('CHANGE-ME:baseUrl', 'https://redmine.acme.org') | ConvertFrom-Json | ForEach-Object { $_.integration }
        Mock Invoke-ITCoreHttp -ParameterFilter { $Method -eq 'GET' } { New-Resp 200 @{ users = @(@{ id = 5 }, @{ id = 9 }) } }
        { Invoke-ITCoreCustomOffboarding -Integration $red -Sam 'ana' -Upn 'ana@acme.org' } | Should -Throw '*2 matching users*'
        Should -Invoke Invoke-ITCoreHttp -Times 0 -Exactly -ParameterFilter { $Method -eq 'PUT' }

        Mock Invoke-ITCoreHttp -ParameterFilter { $Method -eq 'GET' } { New-Resp 200 @{ users = @() } }
        (Invoke-ITCoreCustomOffboarding -Integration $red -Sam 'ana' -Upn 'ana@acme.org') | Should -Be 'Skipped'
    }

    It 'builds the body as JSON from an object (Redmine lock)' {
        $red = (Get-Content (Join-Path $script:Root 'config\integrations\redmine.json') -Raw).Replace('CHANGE-ME:baseUrl', 'https://redmine.acme.org') | ConvertFrom-Json | ForEach-Object { $_.integration }
        Mock Invoke-ITCoreHttp -ParameterFilter { $Method -eq 'GET' } { New-Resp 200 @{ users = @(@{ id = 7 }) } }
        Mock Invoke-ITCoreHttp -ParameterFilter { $Method -eq 'PUT' } { New-Resp 204 $null }
        (Invoke-ITCoreCustomOffboarding -Integration $red -Sam 'ana' -Upn 'ana@acme.org') | Should -Be 'Done'
        Should -Invoke Invoke-ITCoreHttp -Times 1 -Exactly -ParameterFilter { $Method -eq 'PUT' -and $Uri -eq 'https://redmine.acme.org/users/7.json' -and $Body -eq '{"user":{"status":3}}' -and $Headers['X-Redmine-API-Key'] -eq 'tok123' }
        Should -Invoke Invoke-ITCoreHttp -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' -and $Uri -eq 'https://redmine.acme.org/users.json?name=ana&limit=5' }
    }

    It 'refuses user values with characters that could alter the request' {
        foreach ($bad in 'a/b', 'a b', 'a?x=1', "a`nb", '../x', 'a#b') {
            { Invoke-ITCoreCustomOffboarding -Integration (New-Okta) -Sam $bad -Upn 'u@acme.org' } | Should -Throw '*not allowed*'
        }
        Should -Invoke Invoke-ITCoreHttp -Times 0 -Exactly
    }

    It 'refuses a saved value with unexpected characters before using it' {
        Mock Invoke-ITCoreHttp -ParameterFilter { $Method -eq 'GET' } { New-Resp 200 @{ id = '../../admin'; status = 'ACTIVE' } }
        { Invoke-ITCoreCustomOffboarding -Integration (New-Okta) -Sam 'jane' -Upn 'jane@acme.org' } | Should -Throw '*unexpected characters*'
        Should -Invoke Invoke-ITCoreHttp -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }
    }

    It 'fails clearly when a secret is missing and sends nothing' {
        Mock Get-ITCoreSecret { $null }
        { Invoke-ITCoreCustomOffboarding -Integration (New-Okta) -Sam 'jane' -Upn 'jane@acme.org' } | Should -Throw '*not stored*'
        Should -Invoke Invoke-ITCoreHttp -Times 0 -Exactly
    }

    It 'sends nothing in dry-run or -WhatIf, and is blocked for a read-only role' {
        $Global:ITCoreDryRun = $true
        Invoke-ITCoreCustomOffboarding -Integration (New-Okta) -Sam 'jane' -Upn 'jane@acme.org' | Out-Null
        $Global:ITCoreDryRun = $false
        Invoke-ITCoreCustomOffboarding -Integration (New-Okta) -Sam 'jane' -Upn 'jane@acme.org' -WhatIf 6>$null | Out-Null
        Should -Invoke Invoke-ITCoreHttp -Times 0 -Exactly
        $Global:ITCoreRole = 'readonly'
        { Invoke-ITCoreCustomOffboarding -Integration (New-Okta) -Sam 'jane' -Upn 'jane@acme.org' } | Should -Throw '*read-only*'
    }

    It 'never logs the token' {
        Mock Invoke-ITCoreHttp -ParameterFilter { $Method -eq 'GET' } { New-Resp 200 @{ id = '00u1abc'; status = 'ACTIVE' } }
        Mock Invoke-ITCoreHttp -ParameterFilter { $Method -eq 'POST' } { New-Resp 200 $null }
        Invoke-ITCoreCustomOffboarding -Integration (New-Okta) -Sam 'jane.doe' -Upn 'jane.doe@acme.org' | Out-Null
        (Get-Content (Get-ITCoreLogPath) -Raw) | Should -Not -Match 'tok123'
        (Get-Content (Get-ITCoreLogPath) -Raw) | Should -Match 'Okta find user -> HTTP 200'
    }
}

Describe 'Invoke-ITCoreHttp transport' {
    BeforeEach {
        $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false
        $Global:Config = [pscustomobject]@{ integrations = [pscustomobject]@{ office365 = [pscustomobject]@{ enabled = $true; usageLocations = @([pscustomobject]@{ officePrefix = 'MX'; usageLocation = 'MX' }) }; custom = @() } }
    }
    It 'never follows redirects (the token must not travel to another host)' {
        Mock Invoke-WebRequest { [pscustomobject]@{ StatusCode = 200; Content = '{}' } }
        Invoke-ITCoreHttp -Uri 'https://a.example/x' -Method GET -Headers @{} | Out-Null
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $MaximumRedirection -eq 0 -and $Uri -eq 'https://a.example/x' }
    }
}

Describe 'JSON path reader' {
    BeforeEach {
        $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false
        $Global:Config = [pscustomobject]@{ integrations = [pscustomobject]@{ office365 = [pscustomobject]@{ enabled = $true; usageLocations = @([pscustomobject]@{ officePrefix = 'MX'; usageLocation = 'MX' }) }; custom = @() } }
    }
    It 'reads nested properties and array items, and returns null when missing' {
        $o = '{"a":{"b":[{"id":"x1"},{"id":"x2"}]},"n":5}' | ConvertFrom-Json
        Get-ITCoreJsonPathValue -Object $o -Path 'a.b[1].id' | Should -Be 'x2'
        Get-ITCoreJsonPathValue -Object $o -Path 'n' | Should -Be 5
        Get-ITCoreJsonPathValue -Object $o -Path 'a.zzz.id' | Should -BeNullOrEmpty
        Get-ITCoreJsonPathValue -Object $o -Path 'a.b[9].id' | Should -BeNullOrEmpty
    }
}

Describe 'Microsoft 365 through Graph' {
    BeforeEach {
        $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false
        $Global:Config = [pscustomobject]@{ integrations = [pscustomobject]@{ office365 = [pscustomobject]@{ enabled = $true; usageLocations = @([pscustomobject]@{ officePrefix = 'MX'; usageLocation = 'MX' }) }; custom = @() } }
        Mock Test-ITCoreGraphInstalled { $true }
        Mock Get-MgContext { [pscustomobject]@{ Account = 'admin@acme.org' } }
        Mock Get-MgSubscribedSku {
            @(
                [pscustomobject]@{ SkuPartNumber = 'ENTERPRISEPACK'; SkuId = '11111111-1111-1111-1111-111111111111'; ConsumedUnits = 9; PrepaidUnits = [pscustomobject]@{ Enabled = 10 } },
                [pscustomobject]@{ SkuPartNumber = 'FLOW_FREE'; SkuId = '22222222-2222-2222-2222-222222222222'; ConsumedUnits = 5; PrepaidUnits = [pscustomobject]@{ Enabled = 5 } }
            )
        }
        Mock Get-MgUser {
            [pscustomobject]@{ Id = 'u-1'; DisplayName = 'Jane Doe'; UserPrincipalName = 'jane@acme.org'; AccountEnabled = $true; OfficeLocation = 'MX-GDL-Remote'; UsageLocation = 'MX'
                AssignedLicenses = @([pscustomobject]@{ SkuId = [guid]'11111111-1111-1111-1111-111111111111' }) }
        }
        Mock Set-MgUserLicense {}
        Mock Update-MgUser {}
    }

    It 'maps a Graph user to the shape the UI used with MSOnline' {
        $u = Get-ITCoreM365User -Upn 'jane@acme.org'
        $u.UserPrincipalName | Should -Be 'jane@acme.org'
        $u.BlockCredential | Should -BeFalse
        $u.Office | Should -Be 'MX-GDL-Remote'
        $u.isLicensed | Should -BeTrue
        $u.Licenses[0].AccountSkuId | Should -Be 'ENTERPRISEPACK'
    }

    It 'lists tenant licenses with free units' {
        $s = @(Get-ITCoreM365Skus)
        $s.Count | Should -Be 2
        ($s | Where-Object AccountSkuId -eq 'ENTERPRISEPACK').ActiveUnits | Should -Be 10
    }

    It 'escapes quotes in the search text' {
        ConvertTo-ITCoreODataString "O'Brien" | Should -Be "O''Brien"
        Find-ITCoreM365User -Search "O'Brien" | Out-Null
        Should -Invoke Get-MgUser -Times 1 -Exactly -ParameterFilter { $Filter -like "*startswith(displayName,'O''Brien')*" }
    }

    It 'removes one license by name' {
        Remove-ITCoreM365License -Upn 'jane@acme.org' -License 'ENTERPRISEPACK'
        Should -Invoke Set-MgUserLicense -Times 1 -Exactly -ParameterFilter { $UserId -eq 'u-1' -and @($RemoveLicenses)[0] -eq '11111111-1111-1111-1111-111111111111' }
    }

    It 'removes all licenses and returns their names; does nothing when there are none' {
        (Remove-ITCoreM365AllLicenses -Upn 'jane@acme.org') | Should -Be 'ENTERPRISEPACK'
        Should -Invoke Set-MgUserLicense -Times 1 -Exactly
        Mock Get-MgUser { [pscustomobject]@{ Id = 'u-2'; UserPrincipalName = 'x@acme.org'; AccountEnabled = $true; AssignedLicenses = @() } }
        @(Remove-ITCoreM365AllLicenses -Upn 'x@acme.org').Count | Should -Be 0
        Should -Invoke Set-MgUserLicense -Times 1 -Exactly
    }

    It 'refuses to assign a license when there are no free units' {
        { Add-ITCoreM365License -Upn 'jane@acme.org' -License 'FLOW_FREE' -Office 'MX-GDL-Remote' } | Should -Throw '*no free units*'
        Should -Invoke Set-MgUserLicense -Times 0 -Exactly
    }

    It 'sets the usage location from the office prefix before assigning' {
        Mock Get-MgUser { [pscustomobject]@{ Id = 'u-3'; UserPrincipalName = 'new@acme.org'; AccountEnabled = $true; UsageLocation = $null; AssignedLicenses = @() } }
        Mock Get-MgSubscribedSku { @([pscustomobject]@{ SkuPartNumber = 'ENTERPRISEPACK'; SkuId = '11111111-1111-1111-1111-111111111111'; ConsumedUnits = 1; PrepaidUnits = [pscustomobject]@{ Enabled = 10 } }) }
        Add-ITCoreM365License -Upn 'new@acme.org' -License 'ENTERPRISEPACK' -Office 'MX-GDL-Remote'
        Should -Invoke Update-MgUser -Times 1 -Exactly -ParameterFilter { $UsageLocation -eq 'MX' }
        Should -Invoke Set-MgUserLicense -Times 1 -Exactly
    }

    It 'fails clearly when no usage location can be derived' {
        Mock Get-MgUser { [pscustomobject]@{ Id = 'u-3'; UserPrincipalName = 'new@acme.org'; AccountEnabled = $true; UsageLocation = $null; AssignedLicenses = @() } }
        Mock Get-MgSubscribedSku { @([pscustomobject]@{ SkuPartNumber = 'ENTERPRISEPACK'; SkuId = '11111111-1111-1111-1111-111111111111'; ConsumedUnits = 1; PrepaidUnits = [pscustomobject]@{ Enabled = 10 } }) }
        { Add-ITCoreM365License -Upn 'new@acme.org' -License 'ENTERPRISEPACK' -Office 'ZZ-XXX' } | Should -Throw '*usage location*'
        Should -Invoke Set-MgUserLicense -Times 0 -Exactly
    }

    It 'asks for write scopes only when the role allows writing' {
        Mock Get-MgContext { $null }
        Mock Connect-MgGraph {}
        Connect-ITCoreGraph
        Should -Invoke Connect-MgGraph -Times 1 -Exactly -ParameterFilter { $Scopes -contains 'User.ReadWrite.All' }
        $Global:ITCoreRole = 'readonly'
        Connect-ITCoreGraph
        Should -Invoke Connect-MgGraph -Times 1 -Exactly -ParameterFilter { $Scopes -contains 'User.Read.All' -and $Scopes -notcontains 'User.ReadWrite.All' }
    }

    It 'explains how to install the module when it is missing' {
        Mock Test-ITCoreGraphInstalled { $false }
        { Connect-ITCoreGraph } | Should -Throw '*Install-Module Microsoft.Graph*'
    }

    It 'blocks license changes for a read-only role and in dry-run' {
        $Global:ITCoreRole = 'readonly'
        { Remove-ITCoreM365License -Upn 'jane@acme.org' -License 'ENTERPRISEPACK' } | Should -Throw '*read-only*'
        $Global:ITCoreRole = 'admin'; $Global:ITCoreDryRun = $true
        Remove-ITCoreM365License -Upn 'jane@acme.org' -License 'ENTERPRISEPACK'
        Should -Invoke Set-MgUserLicense -Times 0 -Exactly
    }
}
