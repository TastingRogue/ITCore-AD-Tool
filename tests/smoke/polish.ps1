# Enter key in lookup boxes, accessible names and remembered window state, on the real window.
$Main_Window.Left = -10000; $Main_Window.Top = -10000; $Main_Window.Show(); $Main_Window.UpdateLayout()
function PressEnter($box) {
    $src = New-Object System.Windows.Interop.HwndSource(0, 0, 0, 0, 0, 'itcore-test', [IntPtr]::Zero)
    $e = New-Object System.Windows.Input.KeyEventArgs([System.Windows.Input.Keyboard]::PrimaryDevice, $src, 0, [System.Windows.Input.Key]::Return)
    $e.RoutedEvent = [System.Windows.UIElement]::KeyDownEvent
    $box.RaiseEvent($e)
}
$script:clicks = @{}
foreach ($pair in @(@('user', $User_TxtBox, $Check_User_btn), @('computer', $Computer_TxtBox, $Check_Computer_btn), @('offboarding', $Offboarding_TxtBox, $Check_Offboarding_btn), @('office', $Office_TxtBox, $Check_Office_btn))) {
    $name = $pair[0]; $script:clicks[$name] = 0
    $btn = $pair[2]
    $btn.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]({ param($s, $a) $script:clicks[$name]++ }.GetNewClosure()))
    PressEnter $pair[1]
}
$out += "enter -> clicks: " + (($script:clicks.GetEnumerator() | Sort-Object Name | % { $_.Name + '=' + $_.Value }) -join ' ')
# accessible names
$lb = [System.Windows.Automation.AutomationProperties]::GetLabeledBy($User_TxtBox)
$out += "user box labeled by='" + $(if ($lb) { $lb.Content } else { '' }) + "'"
$out += "report grid name='" + [System.Windows.Automation.AutomationProperties]::GetName($Report_Grid) + "' filter name='" + [System.Windows.Automation.AutomationProperties]::GetName($Report_Filter) + "'"
# remembered window state
$Main_Window.Left = 40; $Main_Window.Top = 30; $Main_Window.Width = 1000; $Main_Window.Height = 650
$MainTabs.SelectedItem = $Reports_Tab
Save-WindowState
$s = Read-ITCoreUiState
$out += "saved: left=" + $s.Left + " width=" + $s.Width + " tab=" + $s.Tab
$MainTabs.SelectedItem = $Search_Tab; $Main_Window.Width = 1200
Restore-WindowState
$out += "restored: width=" + $Main_Window.Width + " tab=" + $MainTabs.SelectedItem.Header
Remove-Item (Get-ITCoreUiStatePath) -ErrorAction SilentlyContinue
