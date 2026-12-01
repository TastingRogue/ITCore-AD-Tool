#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = Join-Path $env:TEMP ("itcore-test-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $Global:ITCoreRoot -Force | Out-Null
    . (Join-Path $script:Root 'src\Core\Logging.ps1')
    . (Join-Path $script:Root 'src\Core\Config.ps1')
    . (Join-Path $script:Root 'src\Core\Version.ps1')
    . (Join-Path $script:Root 'src\Core\Requirements.ps1')
    $script:Work = Join-Path $env:TEMP ("itcore-p5-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $script:Work -Force | Out-Null
}

AfterAll {
    Remove-Item -LiteralPath $Global:ITCoreRoot -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Test-ITCoreRequirements' {
    It 'returns the expected checks without touching the configuration' {
        $checks = Test-ITCoreRequirements -SkipConfig
        $names = $checks.Name -join '|'
        $names | Should -Match 'PowerShell 5.1'
        $names | Should -Match 'ActiveDirectory PowerShell module'
        $names | Should -Match 'Segoe MDL2 Assets'
        $names | Should -Not -Match 'Configuration file'
    }

    It 'reports the AD module state truthfully' {
        $c = Test-ITCoreRequirements -SkipConfig | Where-Object { $_.Name -like 'ActiveDirectory*' }
        $c.Ok | Should -Be ([bool](Get-Module -ListAvailable ActiveDirectory))
        if (-not $c.Ok) { $c.Fix | Should -Match 'Rsat|RSAT' }
    }

    It 'treats a missing AD module as a blocking error and a missing domain as a warning' {
        $checks = Test-ITCoreRequirements -SkipConfig
        ($checks | Where-Object { $_.Name -like 'ActiveDirectory*' }).Severity | Should -Be 'Error'
        ($checks | Where-Object { $_.Name -like 'Computer joined*' }).Severity | Should -Be 'Warning'
    }

    It 'includes a configuration check that fails with a fix when the file is missing' {
        $env:ITCORE_CONFIG = Join-Path $script:Work 'nope.json'
        try {
            $c = Test-ITCoreRequirements | Where-Object { $_.Name -eq 'Configuration file' }
            $c.Ok | Should -BeFalse
            $c.Fix | Should -Match 'Setup-ITCore'
        }
        finally { Remove-Item Env:\ITCORE_CONFIG -ErrorAction SilentlyContinue }
    }

    It 'formats only problems when asked' {
        $checks = @(
            [pscustomobject]@{ Name = 'Good'; Ok = $true; Severity = 'Error'; Detail = 'fine'; Fix = '' },
            [pscustomobject]@{ Name = 'Bad'; Ok = $false; Severity = 'Error'; Detail = 'broken'; Fix = 'do this' }
        )
        $text = Format-ITCoreRequirements -Checks $checks -OnlyProblems
        $text | Should -Match '\[FAIL\] Bad: broken'
        $text | Should -Match 'do this'
        $text | Should -Not -Match 'Good'
    }
}

Describe 'Install-ITCore.ps1' {
    BeforeEach {
        $script:Inst = Join-Path $script:Work ("inst-" + [guid]::NewGuid())
        $script:Menu = Join-Path $script:Work ("menu-" + [guid]::NewGuid())
        $script:Startup = Join-Path $script:Work ("startup-" + [guid]::NewGuid())
        $script:InstArgs = @{ InstallPath = $script:Inst; StartMenuFolder = $script:Menu; StartupFolder = $script:Startup; SkipSetup = $true }
    }

    It 'copies the program, creates the shortcut and does not ship credentials or tests' {
        $splat = $script:InstArgs; & (Join-Path $script:Root 'Install-ITCore.ps1') @splat 6>$null | Out-Null
        Test-Path (Join-Path $script:Inst 'ITCore.ps1') | Should -BeTrue
        Test-Path (Join-Path $script:Inst 'src\Core\Config.ps1') | Should -BeTrue
        Test-Path (Join-Path $script:Inst 'resources\Theme.xaml') | Should -BeTrue
        Test-Path (Join-Path $script:Inst 'config\itcore.config.example.json') | Should -BeTrue
        Test-Path (Join-Path $script:Inst 'config\integrations\okta.json') | Should -BeTrue
        Test-Path (Join-Path $script:Inst 'tests') | Should -BeFalse
        Test-Path (Join-Path $script:Inst 'infos') | Should -BeFalse
        Test-Path (Join-Path $script:Inst 'config\itcore.config.json') | Should -BeFalse

        $lnk = Join-Path $script:Menu 'ITCore.lnk'
        Test-Path $lnk | Should -BeTrue
        $sh = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
        $sh.Arguments | Should -Match '-STA'
        $sh.Arguments.Contains((Join-Path $script:Inst 'ITCore.ps1')) | Should -BeTrue
        $sh.WorkingDirectory | Should -Be $script:Inst
        Test-Path (Join-Path $script:Startup 'ITCore.lnk') | Should -BeFalse
    }

    It 'creates the startup shortcut only when asked' {
        $splat = $script:InstArgs; & (Join-Path $script:Root 'Install-ITCore.ps1') @splat -StartWithWindows 6>$null | Out-Null
        Test-Path (Join-Path $script:Startup 'ITCore.lnk') | Should -BeTrue
    }

    It 'upgrades the program but keeps configuration, credentials and logs' {
        $splat = $script:InstArgs; & (Join-Path $script:Root 'Install-ITCore.ps1') @splat 6>$null | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:Inst 'infos\secrets') -Force | Out-Null
        'keep-me' | Set-Content (Join-Path $script:Inst 'config\itcore.config.json')
        'secret' | Set-Content (Join-Path $script:Inst 'infos\secrets\x.secret')
        New-Item -ItemType Directory -Path (Join-Path $script:Inst 'logs') -Force | Out-Null
        'log' | Set-Content (Join-Path $script:Inst 'logs\itcore-20200101.log')
        'stale' | Set-Content (Join-Path $script:Inst 'src\stale-file.ps1')

        $splat = $script:InstArgs; & (Join-Path $script:Root 'Install-ITCore.ps1') @splat 6>$null | Out-Null

        (Get-Content (Join-Path $script:Inst 'config\itcore.config.json') -Raw).Trim() | Should -Be 'keep-me'
        Test-Path (Join-Path $script:Inst 'infos\secrets\x.secret') | Should -BeTrue
        Test-Path (Join-Path $script:Inst 'logs\itcore-20200101.log') | Should -BeTrue
        Test-Path (Join-Path $script:Inst 'src\stale-file.ps1') | Should -BeFalse
    }

    It 'uninstalls with -KeepData and leaves configuration and credentials' {
        $splat = $script:InstArgs; & (Join-Path $script:Root 'Install-ITCore.ps1') @splat 6>$null | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:Inst 'infos') -Force | Out-Null
        'keep' | Set-Content (Join-Path $script:Inst 'infos\a.role')
        & (Join-Path $script:Root 'Install-ITCore.ps1') -InstallPath $script:Inst -StartMenuFolder $script:Menu -StartupFolder $script:Startup -Uninstall -KeepData 6>$null
        Test-Path (Join-Path $script:Inst 'ITCore.ps1') | Should -BeFalse
        Test-Path (Join-Path $script:Inst 'src') | Should -BeFalse
        Test-Path (Join-Path $script:Inst 'infos\a.role') | Should -BeTrue
        Test-Path (Join-Path $script:Menu 'ITCore.lnk') | Should -BeFalse
    }

    It 'uninstalls everything without -KeepData' {
        $splat = $script:InstArgs; & (Join-Path $script:Root 'Install-ITCore.ps1') @splat 6>$null | Out-Null
        & (Join-Path $script:Root 'Install-ITCore.ps1') -InstallPath $script:Inst -StartMenuFolder $script:Menu -StartupFolder $script:Startup -Uninstall 6>$null
        Test-Path $script:Inst | Should -BeFalse
    }

    It 'refuses to remove a folder that is not an ITCore installation' {
        $other = Join-Path $script:Work 'not-itcore'
        New-Item -ItemType Directory -Path $other -Force | Out-Null
        'important' | Set-Content (Join-Path $other 'data.txt')
        { & (Join-Path $script:Root 'Install-ITCore.ps1') -InstallPath $other -StartMenuFolder $script:Menu -StartupFolder $script:Startup -Uninstall } | Should -Throw '*Nothing to uninstall*'
        Test-Path (Join-Path $other 'data.txt') | Should -BeTrue
    }

    It 'makes no changes with -WhatIf' {
        $splat = $script:InstArgs; & (Join-Path $script:Root 'Install-ITCore.ps1') @splat -WhatIf 6>$null 3>$null | Out-Null
        Test-Path (Join-Path $script:Inst 'ITCore.ps1') | Should -BeFalse
        Test-Path (Join-Path $script:Menu 'ITCore.lnk') | Should -BeFalse
    }
}

Describe 'Build-Package.ps1' {
    BeforeAll {
        $script:Out = Join-Path $script:Work 'dist'
        $script:Pkg = & (Join-Path $script:Root 'tools\Build-Package.ps1') -OutputPath $script:Out
        $script:Entries = @()
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $z = [IO.Compression.ZipFile]::OpenRead($script:Pkg.Package)
        try { $script:Entries = @($z.Entries | ForEach-Object { $_.FullName.Replace('\', '/') }) } finally { $z.Dispose() }
    }

    It 'creates a zip named after the version, with a matching checksum file' {
        $script:Pkg.Package | Should -BeLike "*ITCore-$($Global:ITCoreVersion).zip"
        $line = (Get-Content "$($script:Pkg.Package).sha256" -Raw).Trim()
        $line | Should -Be "$($script:Pkg.Sha256)  ITCore-$($Global:ITCoreVersion).zip"
        (Get-FileHash $script:Pkg.Package -Algorithm SHA256).Hash.ToLowerInvariant() | Should -Be $script:Pkg.Sha256
    }

    It 'contains the program, installer and example configuration' {
        $script:Entries | Should -Contain "ITCore-$($Global:ITCoreVersion)/ITCore.ps1"
        $script:Entries | Should -Contain "ITCore-$($Global:ITCoreVersion)/Install-ITCore.ps1"
        $script:Entries | Should -Contain "ITCore-$($Global:ITCoreVersion)/config/itcore.config.example.json"
        $script:Entries | Should -Contain "ITCore-$($Global:ITCoreVersion)/src/UI/Dialogs.cs"
        $script:Entries | Should -Contain "ITCore-$($Global:ITCoreVersion)/config/integrations/okta.json"
    }

    It 'never contains credentials, local configuration, logs, tests or git data' {
        ($script:Entries -match '/infos/|\.secret$|\.password$|\.role$|itcore\.config\.json$|/logs/|/tests/|/\.git/|slackpublish/') | Should -BeNullOrEmpty
    }

    It 'is small (no old Slack robot, no browser drivers)' {
        $script:Pkg.SizeMB | Should -BeLessThan 5
    }

    It 'refuses to build when a secret-like value is present' {
        $bad = Join-Path $script:Root 'docs\_pester_secret_check.md'
        try {
            ('token: ' + 'xo' + 'xp-' + '1234567890' + '-abcdefghij') | Set-Content $bad
            { & (Join-Path $script:Root 'tools\Build-Package.ps1') -OutputPath (Join-Path $script:Work 'dist2') } | Should -Throw '*Package refused*'
        }
        finally { Remove-Item $bad -Force -ErrorAction SilentlyContinue }
    }
}
