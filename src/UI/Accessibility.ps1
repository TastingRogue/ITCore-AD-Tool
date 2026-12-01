# ITCore - gives every input a name that screen readers can announce.
# Inputs sit next to a Label in the XAML, so each one is linked to the nearest Label before it (LabeledBy).
# Without a Label the tooltip is used, and a table takes the header of the Expander that holds it.
function Set-ITCoreAccessibleNames {
    param([Parameter(Mandatory)][System.Windows.DependencyObject]$Root)
    $named = 0
    $visit = {
        param($node)
        $children = @([System.Windows.LogicalTreeHelper]::GetChildren($node) | Where-Object { $_ -is [System.Windows.DependencyObject] })
        $lastLabel = $null
        foreach ($c in $children) {
            if ($c -is [System.Windows.Controls.Label]) { $lastLabel = $c }
            $isInput = ($c -is [System.Windows.Controls.TextBox]) -or ($c -is [System.Windows.Controls.PasswordBox]) -or
                ($c -is [System.Windows.Controls.ComboBox]) -or ($c -is [System.Windows.Controls.DataGrid])
            if ($isInput) {
                $has = [System.Windows.Automation.AutomationProperties]::GetName($c) -or [System.Windows.Automation.AutomationProperties]::GetLabeledBy($c)
                if (-not $has) {
                    if ($lastLabel) { [System.Windows.Automation.AutomationProperties]::SetLabeledBy($c, $lastLabel); $lastLabel = $null; $script:named++ }
                    elseif ($c.ToolTip -is [string] -and $c.ToolTip) { [System.Windows.Automation.AutomationProperties]::SetName($c, [string]$c.ToolTip); $script:named++ }
                    else {
                        $p = [System.Windows.LogicalTreeHelper]::GetParent($c)
                        while ($p -and -not ($p -is [System.Windows.Controls.Expander])) { $p = [System.Windows.LogicalTreeHelper]::GetParent($p) }
                        if ($p -and $p.Header -is [string]) { [System.Windows.Automation.AutomationProperties]::SetName($c, [string]$p.Header); $script:named++ }
                    }
                }
            }
            & $visit $c
        }
    }
    $script:named = 0
    & $visit $Root
    return $script:named
}
