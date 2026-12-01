# Global search and reports through the REAL background runner. AD is faked inside the runspace.
$Main_Window.Left = -10000; $Main_Window.Top = -10000; $Main_Window.Show(); $Main_Window.UpdateLayout()
$Global:ITCoreBackgroundSkipAd = $true
$Global:ITCoreBackgroundInit = @'
function Get-ADUser { param($Filter, $Properties, $ResultSetSize, $SearchBase, $Credential)
    Start-Sleep -Milliseconds 700
    @([pscustomobject]@{ SamAccountName = 'jane.doe'; Name = 'Jane Doe'; Department = 'IT'; Mail = 'jane@x'; Enabled = $true; LockedOut = $false; LastLogonDate = (Get-Date).AddDays(-300); whenCreated = (Get-Date).AddDays(-900) },
      [pscustomobject]@{ SamAccountName = 'jane.off'; Name = 'Jane Off'; Department = ''; Mail = ''; Enabled = $false; LockedOut = $false; LastLogonDate = $null; whenCreated = (Get-Date).AddDays(-20) }) }
function Get-ADComputer { param($Filter, $Properties, $ResultSetSize) @([pscustomobject]@{ Name = 'JANE-PC'; Enabled = $true; OperatingSystem = 'Windows 11' }) }
'@
function Pump($ms) { $sw = [Diagnostics.Stopwatch]::StartNew(); while ($sw.ElapsedMilliseconds -lt $ms) { $Main_Window.Dispatcher.Invoke([Action]{}, 'ApplicationIdle'); Start-Sleep -Milliseconds 30 } }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }

$out += "tabs=" + (($MainTabs.Items | ? { $_.Visibility -eq 'Visible' } | % { $_.Header }) -join ' | ')
$out += "first selected=" + $MainTabs.SelectedItem.Header

# search too short -> warning toast, nothing started
$Search_Text.Text = 'a'; Click $Search_btn
$out += "short search -> busy=" + (Test-ITCoreBackgroundBusy -Key 'search') + " toasts=" + [ITCore.UI.Dialogs]::ActiveToasts.Count

# real search: the window must stay responsive while the (slow) query runs
$Search_Text.Text = 'jane'; $Search_Scope.SelectedIndex = 0
$t0 = Get-Date; Click $Search_btn; $returned = ((Get-Date) - $t0).TotalMilliseconds
$out += ("click returned in {0:N0} ms; busy={1}; button enabled={2}; status='{3}'" -f $returned, (Test-ITCoreBackgroundBusy -Key 'search'), $Search_btn.IsEnabled, $Search_Status.Content)
Click $Search_btn   # second click while running must be ignored
Pump 4000
$rows = @($Search_Grid.ItemsSource)
$out += "search rows=" + $rows.Count + " -> " + (($rows | % { $_.Type + ':' + $_.Account + '/' + $_.Status }) -join ', ')
$out += "after: busy=" + (Test-ITCoreBackgroundBusy -Key 'search') + " button enabled=" + $Search_btn.IsEnabled + " status='" + $Search_Status.Content + "'"

# open a result with a double-click: the Users tab is selected and its own lookup is run
$Search_Grid.SelectedItem = ($rows | ? { $_.Account -eq 'jane.doe' })
$script:opened = $null
$script:seen = @(); $User_TxtBox.Add_TextChanged({ $script:seen += $User_TxtBox.Text })
$args2 = New-Object System.Windows.Input.MouseButtonEventArgs([System.Windows.Input.Mouse]::PrimaryDevice, 0, [System.Windows.Input.MouseButton]::Left)
$args2.RoutedEvent = [System.Windows.Controls.Control]::MouseDoubleClickEvent
$Search_Grid.RaiseEvent($args2)
$out += "double-click -> tab=" + $MainTabs.SelectedItem.Header + " text written=" + (($script:seen | ? { $_ }) -join ",")

# report through the same runner
$Report_Type.SelectedIndex = 0; $Report_Days.Text = '90'
Click $Report_Run_btn
$out += "report running: button enabled=" + $Report_Run_btn.IsEnabled + " status='" + $Report_Status.Content + "'"
Pump 4000
$rr = @($Report_Grid.ItemsSource)
$out += "report rows=" + $rr.Count + " accounts=" + (($rr | % { $_.Account }) -join ',') + " button enabled=" + $Report_Run_btn.IsEnabled + " status='" + $Report_Status.Content + "'"
