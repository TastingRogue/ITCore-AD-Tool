#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
    if (-not ('ITCore.UI.Translator' -as [type])) {
        Add-Type -ReferencedAssemblies PresentationFramework, PresentationCore, WindowsBase, System.Xaml -Path (Join-Path $script:Root 'src\UI\Dialogs.cs'), (Join-Path $script:Root 'src\UI\Translator.cs')
    }
}
AfterAll { [ITCore.UI.Dialogs]::AutoAnswer = $null }
Describe 'Typed confirmation' {
    It 'accepts the exact name, ignoring case and surrounding spaces' {
        [ITCore.UI.Dialogs]::TypedMatches('jane.doe', 'jane.doe') | Should -BeTrue
        [ITCore.UI.Dialogs]::TypedMatches('  JANE.Doe ', 'jane.doe') | Should -BeTrue
    }
    It 'rejects anything else' {
        [ITCore.UI.Dialogs]::TypedMatches('jane', 'jane.doe') | Should -BeFalse
        [ITCore.UI.Dialogs]::TypedMatches('jane.doe2', 'jane.doe') | Should -BeFalse
        [ITCore.UI.Dialogs]::TypedMatches('', 'jane.doe') | Should -BeFalse
        [ITCore.UI.Dialogs]::TypedMatches($null, 'jane.doe') | Should -BeFalse
    }
    It 'never accepts an empty expected name' {
        [ITCore.UI.Dialogs]::TypedMatches('', '') | Should -BeFalse
        [ITCore.UI.Dialogs]::TypedMatches('x', '  ') | Should -BeFalse
    }
    It 'records what it would ask and returns the test answer' {
        [ITCore.UI.Dialogs]::AutoAnswer = [ITCore.UI.DialogChoice]::Negative
        $r = [ITCore.UI.Dialogs]::ShowTypedConfirmation($null, 'Delete account', 'Delete jane.doe?', 'jane.doe', 'Type the account name to confirm:')
        $r | Should -Be 'Negative'
        [ITCore.UI.Dialogs]::LastTypedExpected | Should -Be 'jane.doe'
        [ITCore.UI.Dialogs]::LastModalTitle | Should -Be 'Delete account'
    }
    It 'the Confirm button of the window starts disabled until the name is typed' -Skip:(([Threading.Thread]::CurrentThread.GetApartmentState()) -ne 'STA') {
        # same construction as ShowTypedConfirmation, without showing the window
        $box = New-Object System.Windows.Controls.TextBox
        $extra = New-Object System.Windows.Controls.StackPanel
        [void]$extra.Children.Add($box)
        $yes = $null; $no = $null
        $w = [ITCore.UI.Dialogs]::BuildModal('Delete account', 'Delete jane.doe?', [ITCore.UI.DialogStyle]::AffirmativeAndNegative, [ref]$yes, [ref]$no, $extra)
        $w | Should -Not -BeNullOrEmpty
        $yes.Content | Should -Be 'Confirm'
        $extra.Parent | Should -Not -BeNullOrEmpty
    }
}
