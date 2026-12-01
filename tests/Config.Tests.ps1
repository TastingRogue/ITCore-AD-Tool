#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = Join-Path $env:TEMP ("itcore-test-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $Global:ITCoreRoot | Out-Null
    . (Join-Path $script:Root 'src\Core\Config.ps1')

    function script:New-ValidConfig {
        Get-Content (Join-Path $script:Root 'config\itcore.config.example.json') -Raw | ConvertFrom-Json | ForEach-Object {
            $_.domain.baseDn = 'DC=ad,DC=acme,DC=org'
            $_.ou.employees = 'OU=Employees,DC=ad,DC=acme,DC=org'
            $_.ou.disabledEmployees = 'OU=Off,DC=ad,DC=acme,DC=org'
            $_.ou.computers = 'OU=PC,DC=ad,DC=acme,DC=org'
            $_.ou.disabledComputers = 'OU=OffPC,DC=ad,DC=acme,DC=org'
            $_
        }
    }
}

AfterAll { Remove-Item -LiteralPath $Global:ITCoreRoot -Recurse -Force -ErrorAction SilentlyContinue }

Describe 'Test-ITCoreConfig' {
    It 'accepts a complete configuration' {
        (Test-ITCoreConfig (New-ValidConfig)).Count | Should -Be 0
    }
    It 'rejects the unedited example' {
        $c = Get-Content (Join-Path $script:Root 'config\itcore.config.example.json') -Raw | ConvertFrom-Json
        (Test-ITCoreConfig $c) -join ' ' | Should -Match 'contoso'
    }
    It 'reports an OU outside the base DN' {
        $c = New-ValidConfig; $c.ou.employees = 'OU=X,DC=other,DC=org'
        (Test-ITCoreConfig $c) -join ' ' | Should -Match 'ou.employees is not inside'
    }
    It 'reports missing required values' {
        $c = New-ValidConfig; $c.access.adminGroup = ''
        (Test-ITCoreConfig $c) -join ' ' | Should -Match 'access.adminGroup'
    }
    It 'validates enabled integrations only' {
        $c = New-ValidConfig; $c.integrations.redmine.enabled = $true; $c.integrations.redmine.baseUrl = ''
        (Test-ITCoreConfig $c) -join ' ' | Should -Match 'redmine.baseUrl'
        $c.integrations.redmine.enabled = $false
        (Test-ITCoreConfig $c).Count | Should -Be 0
    }
    It 'detects a country that references an unknown company' {
        $c = New-ValidConfig; $c.onboarding.enabled = $true; $c.onboarding.countries[0].companies = @('Nope')
        (Test-ITCoreConfig $c) -join ' ' | Should -Match "unknown company 'Nope'"
    }
}

Describe 'Import-ITCoreConfig' {
    It 'fails with a readable message when the file is missing' {
        { Import-ITCoreConfig -Path (Join-Path $Global:ITCoreRoot 'missing.json') } | Should -Throw '*not found*'
    }
    It 'fails on invalid JSON' {
        $p = Join-Path $Global:ITCoreRoot 'bad.json'; '{ nope' | Set-Content $p
        { Import-ITCoreConfig -Path $p } | Should -Throw '*not valid JSON*'
    }
    It 'defaults protected groups and disables optional sections' {
        $c = New-ValidConfig
        $c.PSObject.Properties.Remove('integrations'); $c.PSObject.Properties.Remove('onboarding')
        $c.access.PSObject.Properties.Remove('protectedGroups')
        $p = Join-Path $Global:ITCoreRoot 'ok.json'; $c | ConvertTo-Json -Depth 10 | Set-Content $p
        $r = Import-ITCoreConfig -Path $p
        $r.access.protectedGroups | Should -Contain 'Domain Admins'
        $r.onboarding.enabled | Should -BeFalse
    }
    It 'resolves a relative Slack robot path against the tool folder' {
        $c = New-ValidConfig; $c.integrations.slack.robotPath = 'bot\r.exe'
        $p = Join-Path $Global:ITCoreRoot 'slack.json'; $c | ConvertTo-Json -Depth 10 | Set-Content $p
        (Import-ITCoreConfig -Path $p).integrations.slack.robotPath | Should -Be (Join-Path $Global:ITCoreRoot 'bot\r.exe')
    }
}

Describe 'Secrets' {
    It 'round-trips a value and never stores it as plain text' {
        Set-ITCoreSecret -Name 'unit-test' -Value (ConvertTo-SecureString 'p@ss-Value' -AsPlainText -Force)
        Get-ITCoreSecret -Name 'unit-test' -AsPlainText | Should -Be 'p@ss-Value'
        (Get-Content (Get-ITCoreSecretPath 'unit-test') -Raw) | Should -Not -Match 'p@ss-Value'
    }
    It 'returns $null for a missing secret' {
        Get-ITCoreSecret -Name 'does-not-exist' | Should -BeNullOrEmpty
    }
    It 'rejects names that could escape the secrets folder' {
        { Get-ITCoreSecretPath -Name '..\evil' } | Should -Throw '*Invalid secret name*'
    }
}
