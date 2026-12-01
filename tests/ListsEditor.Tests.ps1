#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = Join-Path $env:TEMP ("itcore-test-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path (Join-Path $Global:ITCoreRoot 'config') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $Global:ITCoreRoot 'logs') -Force | Out-Null
    foreach ($f in 'Core\Logging.ps1', 'Core\Config.ps1', 'Integrations\Custom.ps1', 'AD\Naming.ps1', 'Core\ListsEditor.ps1') { . (Join-Path $script:Root "src\$f") }
    $script:ConfigPath = Join-Path $Global:ITCoreRoot 'config\itcore.config.json'
    $env:ITCORE_CONFIG = $script:ConfigPath
    function script:Reset-Config { Copy-Item (Join-Path $script:Root 'tests\smoke\smoke.config.json') $script:ConfigPath -Force }
}
AfterAll {
    Remove-Item Env:\ITCORE_CONFIG -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $Global:ITCoreRoot -Recurse -Force -ErrorAction SilentlyContinue
}
Describe 'Form checks' {
    It 'needs a name, and an office unless the company is remote' {
        { New-ITCoreListItem -List companies -Form ([pscustomobject]@{ name = ' '; office = 'X'; remote = $false }) } | Should -Throw '*name is required*'
        { New-ITCoreListItem -List companies -Form ([pscustomobject]@{ name = 'A'; office = ''; remote = $false }) } | Should -Throw '*office*'
        $r = New-ITCoreListItem -List companies -Form ([pscustomobject]@{ name = ' Remote Co '; office = 'ignored'; remote = $true })
        $r.name | Should -Be 'Remote Co'
        $r.remote | Should -BeTrue
        $r.PSObject.Properties['office'] | Should -BeNullOrEmpty
    }
    It 'checks the country code and keeps the clean values' {
        $form = [pscustomobject]@{ name = 'France'; code = 'FR!'; officePrefix = 'FR'; groupName = 'FR-Employees'; addressFields = $true; fixedState = ''; companies = @('A', ' A ', '') }
        { New-ITCoreListItem -List countries -Form $form } | Should -Throw '*code*'
        $form.code = 'FR'
        $r = New-ITCoreListItem -List countries -Form $form
        @($r.companies).Count | Should -Be 1
    }
    It 'asks departments for a manager and a title only while onboarding is on' {
        $form = [pscustomobject]@{ code = 'HR'; managers = @(); titles = @() }
        { New-ITCoreListItem -List departments -Form $form -OnboardingEnabled $true } | Should -Throw '*manager*'
        (New-ITCoreListItem -List departments -Form $form -OnboardingEnabled $false).code | Should -Be 'HR'
    }
    It 'removes repeated managers and titles, ignoring case' {
        $r = New-ITCoreListItem -List departments -Form ([pscustomobject]@{ code = 'HR'; managers = @('Ana', 'ana', ' Bob '); titles = @('Clerk', 'Clerk') }) -OnboardingEnabled $true
        ($r.managers -join ',') | Should -Be 'Ana,Bob'
        @($r.titles).Count | Should -Be 1
    }
}
Describe 'Editing the lists' {
    BeforeEach { Reset-Config }
    It 'adds a department and keeps the others' {
        $cfg = Read-ITCoreConfigFile
        $item = New-ITCoreListItem -List departments -Form ([pscustomobject]@{ code = 'HR'; managers = @('Ana'); titles = @('Recruiter') }) -OnboardingEnabled $true
        Set-ITCoreListItem -Config $cfg -List departments -Item $item | Out-Null
        ($cfg.onboarding.departments.code -join ',') | Should -Be 'SD,IT,HR'
    }
    It 'edits an item in place, keeping its position' {
        $cfg = Read-ITCoreConfigFile
        $item = New-ITCoreListItem -List departments -Form ([pscustomobject]@{ code = 'SD'; managers = @('New Boss'); titles = @('Dev') }) -OnboardingEnabled $true
        Set-ITCoreListItem -Config $cfg -List departments -OriginalKey 'SD' -Item $item | Out-Null
        $cfg.onboarding.departments[0].managers | Should -Be 'New Boss'
        @($cfg.onboarding.departments).Count | Should -Be 2
    }
    It 'refuses a duplicate, ignoring case' {
        $cfg = Read-ITCoreConfigFile
        $item = New-ITCoreListItem -List departments -Form ([pscustomobject]@{ code = 'it'; managers = @('A'); titles = @('B') }) -OnboardingEnabled $true
        { Set-ITCoreListItem -Config $cfg -List departments -Item $item } | Should -Throw '*already exists*'
    }
    It 'renames a company everywhere it is used' {
        $cfg = Read-ITCoreConfigFile
        $item = New-ITCoreListItem -List companies -Form ([pscustomobject]@{ name = 'Acme Remote Team'; remote = $true })
        Set-ITCoreListItem -Config $cfg -List companies -OriginalKey 'Acme Remote' -Item $item | Out-Null
        foreach ($c in $cfg.onboarding.countries) { $c.companies | Should -Contain 'Acme Remote Team'; $c.companies | Should -Not -Contain 'Acme Remote' }
    }
    It 'reports what uses a company and removes it from the countries when deleted' {
        $cfg = Read-ITCoreConfigFile
        (Get-ITCoreListItemUsage -Config $cfg -List companies -Key 'Acme Remote').Count | Should -Be 3
        Remove-ITCoreListItem -Config $cfg -List companies -Key 'Acme Remote' | Out-Null
        @($cfg.onboarding.companies).Count | Should -Be 3
        foreach ($c in $cfg.onboarding.countries) { $c.companies | Should -Not -Contain 'Acme Remote' }
    }
    It 'refuses a country that lists a company that does not exist' {
        $cfg = Read-ITCoreConfigFile
        $item = New-ITCoreListItem -List countries -Form ([pscustomobject]@{ name = 'France'; code = 'FR'; officePrefix = 'FR'; groupName = 'FR-E'; addressFields = $true; fixedState = ''; companies = @('Nobody Inc') })
        { Set-ITCoreListItem -Config $cfg -List countries -Item $item } | Should -Throw '*does not exist*'
    }
    It 'says so when the item was removed by someone else' {
        $cfg = Read-ITCoreConfigFile
        { Remove-ITCoreListItem -Config $cfg -List departments -Key 'ZZ' } | Should -Throw '*no longer exists*'
    }
    It 'sets the e-mail formats and refuses an empty list' {
        $cfg = Read-ITCoreConfigFile
        Set-ITCoreNamingLists -Config $cfg -Options @('flast', '{f}.{last}') -Fallbacks @('first.last2') -ThreeWordNames middle | Out-Null
        ($cfg.onboarding.naming.options -join ',') | Should -Be 'flast,{f}.{last}'
        $cfg.onboarding.naming.threeWordNames | Should -Be 'middle'
        { Set-ITCoreNamingLists -Config $cfg -Options @(' ') } | Should -Throw '*at least one*'
    }
    It 'keeps single-item lists as lists in the saved file' {
        $cfg = Read-ITCoreConfigFile
        Remove-ITCoreListItem -Config $cfg -List departments -Key 'IT' | Out-Null
        Save-ITCoreConfigFile -Config $cfg
        $raw = Get-Content $script:ConfigPath -Raw -Encoding UTF8
        $raw | Should -Match '"departments":\s*\['
        $again = Read-ITCoreConfigFile
        @($again.onboarding.departments).Count | Should -Be 1
        @($again.onboarding.departments[0].managers).Count | Should -Be 1
    }
}
Describe 'Saving' {
    BeforeEach { Reset-Config; Remove-Item (Join-Path $Global:ITCoreRoot 'config\backups') -Recurse -Force -ErrorAction SilentlyContinue }
    It 'writes the file and keeps a backup of the previous one' {
        $cfg = Read-ITCoreConfigFile
        Set-ITCoreOnboardingGeneral -Config $cfg -Enabled $true -GroupContainer 'CN=Users,DC=x' -CompanyPhone '123' -InitialPasswordPrefix 'Hi@' | Out-Null
        Save-ITCoreConfigFile -Config $cfg
        (Read-ITCoreConfigFile).onboarding.companyPhone | Should -Be '123'
        @(Get-ChildItem (Join-Path $Global:ITCoreRoot 'config\backups') -Filter '*.json').Count | Should -Be 1
        (Get-Content (Get-ChildItem (Join-Path $Global:ITCoreRoot 'config\backups') -Filter '*.json')[0].FullName -Raw -Encoding UTF8 | ConvertFrom-Json).onboarding.companyPhone | Should -Be '5550100'
    }
    It 'does not touch the file when the result would be invalid' {
        $before = (Get-FileHash $script:ConfigPath).Hash
        $cfg = Read-ITCoreConfigFile
        $cfg.onboarding.departments = @()
        { Save-ITCoreConfigFile -Config $cfg } | Should -Throw '*departments is empty*'
        (Get-FileHash $script:ConfigPath).Hash | Should -Be $before
        Test-Path ($script:ConfigPath + '.new') | Should -BeFalse
        Test-Path (Join-Path $Global:ITCoreRoot 'config\backups') | Should -BeFalse
    }
    It 'keeps only the last 10 backups' {
        1..13 | ForEach-Object { Save-ITCoreConfigFile -Config (Read-ITCoreConfigFile); Start-Sleep -Milliseconds 15 }
        @(Get-ChildItem (Join-Path $Global:ITCoreRoot 'config\backups') -Filter '*.json').Count | Should -Be 10
    }
    It 'loads again with Import-ITCoreConfig after an edit' {
        $cfg = Read-ITCoreConfigFile
        $item = New-ITCoreListItem -List departments -Form ([pscustomobject]@{ code = 'HR'; managers = @('Ana'); titles = @('Recruiter') }) -OnboardingEnabled $true
        Set-ITCoreListItem -Config $cfg -List departments -Item $item | Out-Null
        Save-ITCoreConfigFile -Config $cfg
        (Import-ITCoreConfig).onboarding.departments.code | Should -Contain 'HR'
    }
}
