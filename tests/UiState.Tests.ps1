#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
$IsStaThread = ([Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA')
BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = Join-Path $env:TEMP ("itcore-test-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $Global:ITCoreRoot -Force | Out-Null
    . (Join-Path $script:Root 'src\Core\UiState.ps1')
    . (Join-Path $script:Root 'src\UI\Accessibility.ps1')
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $script:IsSta = ([Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA')
}
AfterAll { Remove-Item -LiteralPath $Global:ITCoreRoot -Recurse -Force -ErrorAction SilentlyContinue }

Describe 'Window state' {
    It 'returns nothing when there is no file' {
        Read-ITCoreUiState | Should -BeNullOrEmpty
    }
    It 'saves and reads the state back' {
        Save-ITCoreUiState -Left 120 -Top 80 -Width 1100 -Height 700 -WindowState Maximized -Tab 'Reports_Tab'
        $s = Read-ITCoreUiState
        $s.Left | Should -Be 120
        $s.Width | Should -Be 1100
        $s.WindowState | Should -Be 'Maximized'
        $s.Tab | Should -Be 'Reports_Tab'
    }
    It 'ignores a damaged file' {
        Set-Content -LiteralPath (Get-ITCoreUiStatePath) -Value '{ not json' -Encoding UTF8
        Read-ITCoreUiState | Should -BeNullOrEmpty
        Set-Content -LiteralPath (Get-ITCoreUiStatePath) -Value '{"Left":"abc","Top":1,"Width":2,"Height":3}' -Encoding UTF8
        Read-ITCoreUiState | Should -BeNullOrEmpty
    }
    It 'keeps a window that is fully on screen as it is' {
        $r = Resolve-ITCoreWindowBounds -State ([pscustomobject]@{ Left = 100; Top = 50; Width = 1000; Height = 650 }) -ScreenLeft 0 -ScreenTop 0 -ScreenWidth 1920 -ScreenHeight 1080
        ($r.Left, $r.Top, $r.Width, $r.Height) -join ',' | Should -Be '100,50,1000,650'
    }
    It 'pulls back a window that was on a monitor that is gone' {
        $r = Resolve-ITCoreWindowBounds -State ([pscustomobject]@{ Left = 2500; Top = 900; Width = 1000; Height = 650 }) -ScreenLeft 0 -ScreenTop 0 -ScreenWidth 1920 -ScreenHeight 1080
        $r.Left | Should -Be 920
        $r.Top | Should -Be 430
    }
    It 'respects the minimum size and the screen size' {
        $small = Resolve-ITCoreWindowBounds -State ([pscustomobject]@{ Left = 0; Top = 0; Width = 300; Height = 200 }) -ScreenLeft 0 -ScreenTop 0 -ScreenWidth 1920 -ScreenHeight 1080
        $small.Width | Should -Be 900
        $small.Height | Should -Be 560
        $big = Resolve-ITCoreWindowBounds -State ([pscustomobject]@{ Left = 0; Top = 0; Width = 5000; Height = 4000 }) -ScreenLeft 0 -ScreenTop 0 -ScreenWidth 1366 -ScreenHeight 768
        $big.Width | Should -Be 1366
        $big.Height | Should -Be 768
    }
    It 'handles a second monitor on the left (negative coordinates)' {
        $r = Resolve-ITCoreWindowBounds -State ([pscustomobject]@{ Left = -1800; Top = 100; Width = 1000; Height = 650 }) -ScreenLeft -1920 -ScreenTop 0 -ScreenWidth 3840 -ScreenHeight 1080
        $r.Left | Should -Be -1800
    }
}
Describe 'Accessible names' {
    It 'links inputs to the label before them, then to the tooltip, then to the expander header' -Skip:(-not $IsStaThread) {
        $panel = New-Object System.Windows.Controls.StackPanel
        $label = New-Object System.Windows.Controls.Label; $label.Content = 'User name'
        $box = New-Object System.Windows.Controls.TextBox
        $tipOnly = New-Object System.Windows.Controls.TextBox; $tipOnly.ToolTip = 'Search text'
        $expander = New-Object System.Windows.Controls.Expander; $expander.Header = 'Results'
        $grid = New-Object System.Windows.Controls.DataGrid
        $expander.Content = $grid
        $named = New-Object System.Windows.Controls.TextBox
        [System.Windows.Automation.AutomationProperties]::SetName($named, 'Already named')
        foreach ($c in $label, $box, $tipOnly, $expander, $named) { [void]$panel.Children.Add($c) }
        $count = Set-ITCoreAccessibleNames -Root $panel
        [System.Windows.Automation.AutomationProperties]::GetLabeledBy($box) | Should -Be $label
        [System.Windows.Automation.AutomationProperties]::GetName($tipOnly) | Should -Be 'Search text'
        [System.Windows.Automation.AutomationProperties]::GetName($grid) | Should -Be 'Results'
        [System.Windows.Automation.AutomationProperties]::GetName($named) | Should -Be 'Already named'
        $count | Should -Be 3
    }
}
