#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = $script:Root
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
    if (-not ('ITCore.UI.Translator' -as [type])) {
        Add-Type -ReferencedAssemblies PresentationFramework, PresentationCore, WindowsBase, System.Xaml -Path (Join-Path $script:Root 'src\UI\Dialogs.cs'), (Join-Path $script:Root 'src\UI\Translator.cs')
    }
    . (Join-Path $script:Root 'src\Core\Logging.ps1')
    . (Join-Path $script:Root 'src\Core\I18n.ps1')

    function script:Load([hashtable]$map) {
        $d = New-Object 'System.Collections.Generic.Dictionary[string,string]'
        foreach ($k in $map.Keys) { $d[$k] = $map[$k] }
        [ITCore.UI.Translator]::Load($d)
    }
}

AfterAll { [ITCore.UI.Translator]::Clear() }

Describe 'Translator' {
    BeforeEach { [ITCore.UI.Translator]::Clear() }

    It 'passes text through when no language is loaded' {
        [ITCore.UI.Translator]::T('Basic infos') | Should -Be 'Basic infos'
        [ITCore.UI.Translator]::Active | Should -BeFalse
    }

    It 'translates exact text, ignoring case as a fallback, and keeps surrounding spaces' {
        Load @{ 'Basic infos' = 'Información básica' }
        [ITCore.UI.Translator]::T('Basic infos') | Should -Be 'Información básica'
        [ITCore.UI.Translator]::T('basic INFOS') | Should -Be 'Información básica'
        [ITCore.UI.Translator]::T("  Basic infos`n") | Should -Be "  Información básica`n"
    }

    It 'leaves unknown text untouched' {
        Load @{ 'Basic infos' = 'x' }
        [ITCore.UI.Translator]::T('Something else') | Should -Be 'Something else'
        [ITCore.UI.Translator]::T('') | Should -Be ''
        [ITCore.UI.Translator]::T($null) | Should -BeNullOrEmpty
    }

    It 'fills markers in templates, in any order' {
        Load @{ 'Account {0} was moved to {1}' = 'Se movió la cuenta {0} a {1}'; '{0} before {1}' = '{1} antes que {0}' }
        [ITCore.UI.Translator]::T('Account jane was moved to OU=X') | Should -Be 'Se movió la cuenta jane a OU=X'
        [ITCore.UI.Translator]::T('a before b') | Should -Be 'b antes que a'
    }

    It 'treats regular-expression characters in keys literally' {
        Load @{ 'Apply {0} action(s)?' = '¿Aplicar {0} acción(es)?' }
        [ITCore.UI.Translator]::T('Apply 3 action(s)?') | Should -Be '¿Aplicar 3 acción(es)?'
        [ITCore.UI.Translator]::T('Apply 3 actions?') | Should -Be 'Apply 3 actions?'
    }

    It 'prefers the more specific template' {
        Load @{ 'Account {0} is disabled' = 'La cuenta {0} está deshabilitada'; '{0} is disabled' = '{0} está deshabilitado' }
        [ITCore.UI.Translator]::T('Account jane is disabled') | Should -Be 'La cuenta jane está deshabilitada'
        [ITCore.UI.Translator]::T('PC-01 is disabled') | Should -Be 'PC-01 está deshabilitado'
    }

    It 'translates the values captured by a marker' {
        Load @{ 'Steps:' = 'Pasos:'; 'Offboarding of {0} finished.' = 'La baja de {0} terminó.'; 'Disable the computers' = 'Deshabilitar los equipos'; 'Result: {0}' = 'Resultado: {0}' }
        [ITCore.UI.Translator]::T('Result: Disable the computers') | Should -Be 'Resultado: Deshabilitar los equipos'
    }

    It 'translates multi-line messages line by line' {
        Load @{ 'Name: {0}' = 'Nombre: {0}'; 'Manager: {0}' = 'Jefe: {0}'; 'The user must change the password.' = 'El usuario debe cambiar la contraseña.' }
        $in = "Name: Ana`nManager: Luis`n`nThe user must change the password."
        [ITCore.UI.Translator]::T($in) | Should -Be "Nombre: Ana`nJefe: Luis`n`nEl usuario debe cambiar la contraseña."
    }

    It 'keeps lines it does not know and preserves indentation' {
        Load @{ 'Done' = 'Listo' }
        [ITCore.UI.Translator]::T("  - Done`n  - Mystery") | Should -Be "  - Done`n  - Mystery"
        [ITCore.UI.Translator]::T("Done`n   Done") | Should -Be "Listo`n   Listo"
    }

    It 'ignores empty translations' {
        Load @{ 'Basic infos' = ''; 'Group' = 'Grupo' }
        [ITCore.UI.Translator]::T('Basic infos') | Should -Be 'Basic infos'
    }

    It 'translates the texts of a WPF tree' {
        Load @{ 'Save' = 'Guardar'; 'Name' = 'Nombre'; 'Details' = 'Detalles'; 'Tip' = 'Consejo'; 'Sidebar' = 'Barra lateral'; 'Title here' = 'Título aquí'; 'Hello' = 'Hola'; 'Column' = 'Columna' }
        $win = New-Object System.Windows.Window; $win.Title = 'Title here'
        $grid = New-Object System.Windows.Controls.Grid
        $btn = New-Object System.Windows.Controls.Button; $btn.Content = 'Save'; $btn.ToolTip = 'Tip'
        $lbl = New-Object System.Windows.Controls.Label; $lbl.Content = 'Name'
        $tb = New-Object System.Windows.Controls.TextBlock; $tb.Text = 'Hello'
        $exp = New-Object System.Windows.Controls.Expander; $exp.Header = 'Details'
        $tabs = New-Object System.Windows.Controls.TabControl; $tabs.Tag = 'Sidebar'
        $item = New-Object System.Windows.Controls.TabItem; $item.Header = 'Save'; [void]$tabs.Items.Add($item)
        $combo = New-Object System.Windows.Controls.ComboBox; $ci = New-Object System.Windows.Controls.ComboBoxItem; $ci.Content = 'Name'; [void]$combo.Items.Add($ci)
        $dg = New-Object System.Windows.Controls.DataGrid; $col = New-Object System.Windows.Controls.DataGridTextColumn; $col.Header = 'Column'; $dg.Columns.Add($col)
        foreach ($c in $btn, $lbl, $tb, $exp, $tabs, $combo, $dg) { [void]$grid.Children.Add($c) }
        $win.Content = $grid

        [ITCore.UI.Translator]::TranslateTree($win)
        $win.Title | Should -Be 'Título aquí'
        $btn.Content | Should -Be 'Guardar'; $btn.ToolTip | Should -Be 'Consejo'
        $lbl.Content | Should -Be 'Nombre'; $tb.Text | Should -Be 'Hola'; $exp.Header | Should -Be 'Detalles'
        $tabs.Tag | Should -Be 'Barra lateral'; $item.Header | Should -Be 'Guardar'
        $ci.Content | Should -Be 'Nombre'; $col.Header | Should -Be 'Columna'
    }

    It 'does not touch non-text content' {
        Load @{ 'Save' = 'Guardar' }
        $btn = New-Object System.Windows.Controls.Button; $inner = New-Object System.Windows.Controls.Grid; $btn.Content = $inner
        [ITCore.UI.Translator]::TranslateTree($btn)
        $btn.Content | Should -Be $inner
    }
}

Describe 'Language selection' {
    It 'resolves auto from the Windows culture and falls back to English' {
        Resolve-ITCoreLanguage -Setting 'auto' -Culture 'es' | Should -Be 'es'
        Resolve-ITCoreLanguage -Setting 'auto' -Culture 'fr' | Should -Be 'en'
        Resolve-ITCoreLanguage -Setting 'auto' -Culture 'en' | Should -Be 'en'
        Resolve-ITCoreLanguage -Setting '' -Culture 'es' | Should -Be 'es'
    }
    It 'honours an explicit setting, case-insensitively, and ignores unsafe values' {
        Resolve-ITCoreLanguage -Setting 'ES' -Culture 'en' | Should -Be 'es'
        Resolve-ITCoreLanguage -Setting 'en' -Culture 'es' | Should -Be 'en'
        Resolve-ITCoreLanguage -Setting '..\x' -Culture 'es' | Should -Be 'en'
        Resolve-ITCoreLanguage -Setting 'xx' -Culture 'es' | Should -Be 'en'
    }
    It 'loads Spanish and then clears it for English' {
        Initialize-ITCoreLanguage -Setting 'es' | Should -Be 'es'
        [ITCore.UI.Translator]::T('Basic infos') | Should -Be 'Información básica'
        Initialize-ITCoreLanguage -Setting 'en' | Should -Be 'en'
        [ITCore.UI.Translator]::T('Basic infos') | Should -Be 'Basic infos'
    }
    It 'T helper translates through the loaded language' {
        Initialize-ITCoreLanguage -Setting 'es' | Out-Null
        T 'Account jane.doe has been successfully deleted' | Should -Be 'La cuenta jane.doe se eliminó correctamente'
        T 'Password for ana has expired' | Should -Be 'La contraseña de ana venció'
        T '3 row(s): 2 ready, 1 with problems.' | Should -Be '3 fila(s): 2 listas, 1 con problemas.'
    }
}

Describe 'Spanish language file' {
    BeforeAll {
        $script:es = [IO.File]::ReadAllText((Join-Path $script:Root 'resources\lang\es.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json
        $script:keys = @(& (Join-Path $script:Root 'tools\Extract-Strings.ps1'))
    }
    It 'has a name and strings' {
        $script:es.name | Should -Be 'Español'
        @($script:es.strings.PSObject.Properties).Count | Should -BeGreaterThan 200
    }
    It 'translates every text the program shows' {
        $have = @($script:es.strings.PSObject.Properties.Name)
        $missing = @($script:keys | Where-Object { $have -notcontains $_ })
        $missing | Should -BeNullOrEmpty
    }
    It 'has no stale keys' {
        $unused = @($script:es.strings.PSObject.Properties.Name | Where-Object { $script:keys -notcontains $_ })
        $unused | Should -BeNullOrEmpty
    }
    It 'keeps the same markers and line breaks as the English text' {
        foreach ($p in $script:es.strings.PSObject.Properties) {
            $a = (([regex]::Matches($p.Name, '\{\d+\}') | ForEach-Object { $_.Value } | Sort-Object) -join ',')
            $b = (([regex]::Matches([string]$p.Value, '\{\d+\}') | ForEach-Object { $_.Value } | Sort-Object) -join ',')
            $b | Should -Be $a -Because "markers of '$($p.Name)'"
            ([regex]::Matches([string]$p.Value, "`n")).Count | Should -Be ([regex]::Matches($p.Name, "`n")).Count -Because "line breaks of '$($p.Name)'"
        }
    }
    It 'has no empty translations' {
        foreach ($p in $script:es.strings.PSObject.Properties) { [string]::IsNullOrWhiteSpace([string]$p.Value) | Should -BeFalse -Because $p.Name }
    }
}
