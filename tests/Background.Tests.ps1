#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = $script:Root
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
    . (Join-Path $script:Root 'src\Core\Logging.ps1')
    . (Join-Path $script:Root 'src\Core\Background.ps1')
    . (Join-Path $script:Root 'src\AD\Search.ps1')
    $Global:ITCoreBackgroundFiles = @('src\Core\Logging.ps1')
    $Global:Config = [pscustomobject]@{ marker = 'config-visible' }
    $Global:ITCoreDryRun = $true
    $Global:ITCoreRole = 'admin'

    function script:Wait-Background([scriptblock]$Until, [int]$TimeoutMs = 20000) {
        $d = [System.Windows.Threading.Dispatcher]::CurrentDispatcher
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while (-not (& $Until) -and $sw.ElapsedMilliseconds -lt $TimeoutMs) {
            $d.Invoke([Action] {}, [System.Windows.Threading.DispatcherPriority]::ApplicationIdle)
            Start-Sleep -Milliseconds 40
        }
        return (& $Until)
    }
}

Describe 'Start-ITCoreBackground' {
    BeforeEach { $script:got = $null; $script:err = $null; $script:done = $false }

    It 'runs the script on another thread and hands the result to OnSuccess' {
        $script:mainThread = [Threading.Thread]::CurrentThread.ManagedThreadId
        Start-ITCoreBackground -SkipActiveDirectory -Script { param($a, $b) [pscustomobject]@{ Sum = $a + $b; Thread = [Threading.Thread]::CurrentThread.ManagedThreadId } } -ArgumentList 2, 3 `
            -OnSuccess { param($r) $script:got = $r; $script:done = $true } -OnError { param($m) $script:err = $m; $script:done = $true }
        (Wait-Background { $script:done }) | Should -BeTrue
        $script:err | Should -BeNullOrEmpty
        @($script:got)[0].Sum | Should -Be 5
        @($script:got)[0].Thread | Should -Not -Be $script:mainThread
    }

    It 'returns to the caller at once while the work continues' {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        Start-ITCoreBackground -SkipActiveDirectory -Script { Start-Sleep -Seconds 2; 'late' } -OnSuccess { param($r) $script:got = $r; $script:done = $true }
        $sw.ElapsedMilliseconds | Should -BeLessThan 1000
        $script:done | Should -BeFalse
        (Wait-Background { $script:done }) | Should -BeTrue
        @($script:got)[0] | Should -Be 'late'
    }

    It 'reports an error from the script through OnError, not as an exception' {
        Start-ITCoreBackground -SkipActiveDirectory -Script { throw 'directory unreachable' } -OnSuccess { param($r) $script:done = $true } -OnError { param($m) $script:err = $m; $script:done = $true }
        (Wait-Background { $script:done }) | Should -BeTrue
        $script:err | Should -Match 'directory unreachable'
        $script:got | Should -BeNullOrEmpty
    }

    It 'logs the failure' {
        Start-ITCoreBackground -SkipActiveDirectory -Script { throw 'boom-for-log' } -OnError { param($m) $script:done = $true }
        (Wait-Background { $script:done }) | Should -BeTrue
        (Get-Content (Get-ITCoreLogPath) -Raw) | Should -Match 'Background task failed: .*boom-for-log'
    }

    It 'gives the script the configuration, flags and the loaded modules' {
        Start-ITCoreBackground -SkipActiveDirectory -Script { [pscustomobject]@{ Marker = $Global:Config.marker; Dry = $Global:ITCoreDryRun; Role = $Global:ITCoreRole; HasLog = [bool](Get-Command Write-ITCoreLog -ErrorAction SilentlyContinue) } } `
            -OnSuccess { param($r) $script:got = $r; $script:done = $true } -OnError { param($m) $script:err = $m; $script:done = $true }
        (Wait-Background { $script:done }) | Should -BeTrue
        $script:err | Should -BeNullOrEmpty
        $r = @($script:got)[0]
        $r.Marker | Should -Be 'config-visible'; $r.Dry | Should -BeTrue; $r.Role | Should -Be 'admin'; $r.HasLog | Should -BeTrue
    }

    It 'refuses a second task with the same key until the first one ends' {
        Start-ITCoreBackground -Key 'k1' -SkipActiveDirectory -Script { Start-Sleep -Seconds 1; 1 } -OnSuccess { param($r) $script:done = $true }
        Test-ITCoreBackgroundBusy -Key 'k1' | Should -BeTrue
        { Start-ITCoreBackground -Key 'k1' -SkipActiveDirectory -Script { 2 } } | Should -Throw '*already running*'
        (Wait-Background { $script:done }) | Should -BeTrue
        Test-ITCoreBackgroundBusy -Key 'k1' | Should -BeFalse
        { Start-ITCoreBackground -Key 'k1' -SkipActiveDirectory -Script { 3 } -OnSuccess { param($r) $script:got = $r } } | Should -Not -Throw
        (Wait-Background { $script:got }) | Should -BeTrue
    }

    It 'lets different keys run together and cleans up when finished' {
        $script:n = 0
        Start-ITCoreBackground -Key 'a' -SkipActiveDirectory -Script { 'a' } -OnSuccess { param($r) $script:n++ }
        Start-ITCoreBackground -Key 'b' -SkipActiveDirectory -Script { 'b' } -OnSuccess { param($r) $script:n++ }
        (Wait-Background { $script:n -eq 2 }) | Should -BeTrue
        (Wait-Background { (Get-ITCoreBackgroundJobCount) -eq 0 }) | Should -BeTrue
    }

    It 'returns several objects as a list' {
        Start-ITCoreBackground -SkipActiveDirectory -Script { 1..3 | ForEach-Object { [pscustomobject]@{ N = $_ } } } -OnSuccess { param($r) $script:got = $r; $script:done = $true }
        (Wait-Background { $script:done }) | Should -BeTrue
        @($script:got).Count | Should -Be 3
    }

    It 'returns an empty result without failing' {
        Start-ITCoreBackground -SkipActiveDirectory -Script { @() } -OnSuccess { param($r) $script:got = @($r); $script:done = $true } -OnError { param($m) $script:err = $m; $script:done = $true }
        (Wait-Background { $script:done }) | Should -BeTrue
        $script:err | Should -BeNullOrEmpty
        @($script:got).Count | Should -Be 0
    }
}

Describe 'Directory search' {
    BeforeAll {
        Set-Item -Path 'function:global:Get-ADUser' -Value { param($Filter, $Properties, $ResultSetSize) }
        Set-Item -Path 'function:global:Get-ADComputer' -Value { param($Filter, $Properties, $ResultSetSize) }
    }

    It 'removes characters that could change the filter' {
        ConvertTo-ITCoreSearchText 'jane*' | Should -Be 'jane'
        ConvertTo-ITCoreSearchText 'a)(objectClass=*' | Should -Be 'aobjectClass'
        ConvertTo-ITCoreSearchText "  José Pérez  " | Should -Be 'José Pérez'
        ConvertTo-ITCoreSearchText "o'brien@acme.org" | Should -Be "o'brien@acme.org"
        ConvertTo-ITCoreSearchText '*' | Should -Be ''
        ConvertTo-ITCoreSearchText $null | Should -Be ''
        (ConvertTo-ITCoreSearchText ('x' * 200)).Length | Should -Be 64
    }

    It 'asks for at least two characters' {
        { Search-ITCoreDirectory -Text 'a' } | Should -Throw '*at least 2*'
        { Search-ITCoreDirectory -Text '**' } | Should -Throw '*at least 2*'
    }

    It 'returns users and computers, sorted, with a status' {
        Mock Get-ADUser {
            @([pscustomobject]@{ SamAccountName = 'jane.doe'; Name = 'Jane Doe'; Department = 'IT'; Mail = 'jane@acme.org'; Enabled = $true; LockedOut = $false },
                [pscustomobject]@{ SamAccountName = 'jane.off'; Name = 'Jane Off'; Department = ''; Mail = ''; Enabled = $false; LockedOut = $false },
                [pscustomobject]@{ SamAccountName = 'jane.lock'; Name = 'Jane Lock'; Department = ''; Mail = 'l@acme.org'; Enabled = $true; LockedOut = $true })
        }
        Mock Get-ADComputer { @([pscustomobject]@{ Name = 'JANE-PC'; Enabled = $true; OperatingSystem = 'Windows 11 Pro' }) }
        $r = @(Search-ITCoreDirectory -Text 'jane')
        $r.Count | Should -Be 4
        ($r | Where-Object Account -eq 'jane.doe').Detail | Should -Be 'IT - jane@acme.org'
        ($r | Where-Object Account -eq 'jane.off').Status | Should -Be 'Disabled'
        ($r | Where-Object Account -eq 'jane.lock').Status | Should -Be 'Locked'
        ($r | Where-Object Account -eq 'JANE-PC').Type | Should -Be 'Computer'
        $r[0].Type | Should -Be 'Computer'
    }

    It 'searches only the requested scope' {
        Mock Get-ADUser { @() }; Mock Get-ADComputer { @() }
        Search-ITCoreDirectory -Text 'jane' -Scope Users | Out-Null
        Should -Invoke Get-ADUser -Times 1 -Exactly
        Should -Invoke Get-ADComputer -Times 0 -Exactly
        Search-ITCoreDirectory -Text 'jane' -Scope Computers | Out-Null
        Should -Invoke Get-ADComputer -Times 1 -Exactly
    }

    It 'limits the number of results asked from the directory' {
        Mock Get-ADUser { @() }; Mock Get-ADComputer { @() }
        Search-ITCoreDirectory -Text 'jane' -Max 7 | Out-Null
        Should -Invoke Get-ADUser -Times 1 -Exactly -ParameterFilter { $ResultSetSize -eq 7 }
        { Search-ITCoreDirectory -Text 'jane' -Max 5000 } | Should -Throw
    }

    It 'returns an empty list when nothing matches' {
        Mock Get-ADUser { $null }; Mock Get-ADComputer { $null }
        @(Search-ITCoreDirectory -Text 'zzzz').Count | Should -Be 0
    }
}
