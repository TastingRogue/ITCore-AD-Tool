BeforeAll {
    $script:Root = Resolve-Path (Join-Path $PSScriptRoot '..')
    $script:Base = Join-Path $env:TEMP ('itc_silent_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    function Invoke-Silent {
        param([string]$Name, [hashtable]$Extra = @{})
        $dir = Join-Path $script:Base $Name
        $splat = @{ InstallPath = $dir; StartMenuFolder = "$dir\_sm"; StartupFolder = "$dir\_st"; Silent = $true; NoLaunch = $true }; foreach ($k in $Extra.Keys) { $splat[$k] = $Extra[$k] }
        & (Join-Path $script:Root 'Install-ITCore.ps1') @splat 6>$null 3>$null | Out-Null
        return $dir
    }
}
AfterAll { Remove-Item $script:Base -Recurse -Force -ErrorAction SilentlyContinue }

Describe 'Silent installation' {
    It 'creates a valid configuration with dry-run on when the domain is known' {
        $old = $env:USERDNSDOMAIN; $env:USERDNSDOMAIN = 'corp.acme.org'
        try { $dir = Invoke-Silent 'auto' } finally { $env:USERDNSDOMAIN = $old }
        $cfg = Get-Content (Join-Path $dir 'config\itcore.config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $cfg.domain.baseDn | Should -Be 'DC=corp,DC=acme,DC=org'
        $cfg.domain.emailDomain | Should -Be 'acme.org'
        $cfg.safety.dryRun | Should -BeTrue
    }
    It 'copies and validates a configuration template' {
        $tpl = Join-Path $script:Base 'tpl.json'
        New-Item -ItemType Directory -Path $script:Base -Force | Out-Null
        Copy-Item (Join-Path $script:Root 'tests\smoke\smoke.config.json') $tpl
        $dir = Invoke-Silent 'tpl' @{ ConfigTemplate = $tpl }
        (Get-Content (Join-Path $dir 'config\itcore.config.json') -Raw -Encoding UTF8 | ConvertFrom-Json).organization.toolTitle | Should -Be 'Contoso AD Tool'
    }
    It 'rejects an invalid template and leaves no configuration behind' {
        $bad = Join-Path $script:Base 'bad.json'
        New-Item -ItemType Directory -Path $script:Base -Force | Out-Null
        Set-Content $bad '{ "schemaVersion": 1 }' -Encoding UTF8
        { Invoke-Silent 'bad' @{ ConfigTemplate = $bad } } | Should -Throw
        Test-Path (Join-Path $script:Base 'bad\config\itcore.config.json') | Should -BeFalse
    }
    It 'keeps an existing configuration' {
        $dir = Join-Path $script:Base 'keep'
        New-Item -ItemType Directory -Path "$dir\config" -Force | Out-Null
        Copy-Item (Join-Path $script:Root 'tests\smoke\smoke.config.json') "$dir\config\itcore.config.json"
        $before = (Get-FileHash "$dir\config\itcore.config.json").Hash
        Invoke-Silent 'keep' | Out-Null
        (Get-FileHash "$dir\config\itcore.config.json").Hash | Should -Be $before
    }
}

