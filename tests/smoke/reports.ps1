# Reports tab through the REAL background runner: report switching, filter, empty state, double-click. AD is faked inside the runspace.
$Main_Window.Left = -10000; $Main_Window.Top = -10000; $Main_Window.Show(); $Main_Window.UpdateLayout()
$Global:ITCoreBackgroundSkipAd = $true
$Global:ITCoreBackgroundInit = @'
function Get-ADUser { param($Filter, $Properties, $ResultSetSize, $SearchBase, $Credential)
    @([pscustomobject]@{ SamAccountName = 'jane.doe'; Name = 'Jane Doe'; Department = 'IT'; Mail = 'jane@x'; PasswordLastSet = (Get-Date).AddDays(-30) },
      [pscustomobject]@{ SamAccountName = 'bob.off'; Name = 'Bob Off'; Department = 'HR'; Mail = 'bob@x'; PasswordLastSet = $null }) }
function Get-ADComputer { param($Filter, $Properties, $ResultSetSize, $SearchBase)
    @([pscustomobject]@{ Name = 'JANE-PC'; OperatingSystem = 'Windows 11'; LastLogonDate = (Get-Date).AddDays(-400); whenCreated = (Get-Date).AddDays(-900) }) }
'@
function Pump($ms) { $sw = [Diagnostics.Stopwatch]::StartNew(); while ($sw.ElapsedMilliseconds -lt $ms) { $Main_Window.Dispatcher.Invoke([Action]{}, 'ApplicationIdle'); Start-Sleep -Milliseconds 30 } }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function DoubleClick($grid) {
    $a = New-Object System.Windows.Input.MouseButtonEventArgs([System.Windows.Input.Mouse]::PrimaryDevice, 0, [System.Windows.Input.MouseButton]::Left)
    $a.RoutedEvent = [System.Windows.Controls.Control]::MouseDoubleClickEvent
    $grid.RaiseEvent($a)
}
function Snap($w, $path) {
    $w.UpdateLayout(); $w.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap([int]$w.ActualWidth, [int]$w.ActualHeight, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($w)
    $e = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $e.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create($path); $e.Save($fs); $fs.Close()
}
New-Item -ItemType Directory -Force "$env:TEMP\shots" | Out-Null
$Main_Window.Height = 700$MainTabs.SelectedItem = $Reports_Tab
$out += "items in the list=" + $Report_Type.Items.Count
$out += "start: description='" + $Report_Description.Text.Substring(0, 30) + "...' param=" + $Report_Param_Block.Visibility + " label='" + $Report_Days_Label.Content + "' days=" + $Report_Days.Text
# a report without a number of days hides the box; one with another default changes the label and value
$Report_Type.SelectedIndex = 2
$out += "locked: param=" + $Report_Param_Block.Visibility
$Report_Type.SelectedIndex = 1
$out += "expiring: param=" + $Report_Param_Block.Visibility + " label='" + $Report_Days_Label.Content + "' days=" + $Report_Days.Text
# invalid number of days -> warning, nothing started
$Report_Days.Text = '0'; Click $Report_Run_btn
$out += "days=0 -> busy=" + (Test-ITCoreBackgroundBusy -Key 'report') + " modal='" + [ITCore.UI.Dialogs]::LastModalMessage + "'"
# run a user report
$Report_Type.SelectedIndex = 4
Click $Report_Run_btn
Pump 3000
$rows = @($Report_Grid.ItemsSource)
$out += "never-expires rows=" + $rows.Count + " (" + (($rows | % { $_.Account + '/' + $_.PasswordLastSet }) -join ', ') + ") status='" + $Report_Status.Content + "' empty=" + $Report_Empty.Visibility
$MainTabs.SelectedItem = $Reports_Tab; Pump 300
Snap $Main_Window "$env:TEMP\shots\reports-data.png"
# filter
$Report_Filter.Text = 'BOB'
$out += "filter BOB -> shown=" + @($Report_Grid.ItemsSource).Count + " status='" + $Report_Status.Content + "'"
$Report_Filter.Text = 'zzz'
$out += "filter zzz -> shown=" + @($Report_Grid.ItemsSource).Count + " empty=" + $Report_Empty.Visibility + " text='" + $Report_Empty.Text + "'"
$Report_Filter.Text = 'jane'
$Report_Grid.SelectedItem = @($Report_Grid.ItemsSource)[0]
$script:seen = @(); $User_TxtBox.Add_TextChanged({ $script:seen += $User_TxtBox.Text })
DoubleClick $Report_Grid
$out += "double-click user -> tab=" + $MainTabs.SelectedItem.Header + " text=" + (($script:seen | ? { $_ }) -join ',')
# switching report empties the old results
$MainTabs.SelectedItem = $Reports_Tab
$Report_Type.SelectedIndex = 3
$out += "after switch: rows=" + @($Report_Grid.ItemsSource).Count + " filter='" + $Report_Filter.Text + "' export rows=" + @($Global:ReportShown).Count
# computer report opens the Computers tab
Click $Report_Run_btn
Pump 3000
$rows = @($Report_Grid.ItemsSource)
$out += "inactive computers rows=" + $rows.Count + " (" + (($rows | % { $_.Account + '/' + $_.DaysInactive }) -join ', ') + ")"
$Report_Grid.SelectedItem = $rows[0]
$script:seenC = @(); $Computer_TxtBox.Add_TextChanged({ $script:seenC += $Computer_TxtBox.Text })
DoubleClick $Report_Grid
$out += "double-click computer -> tab=" + $MainTabs.SelectedItem.Header + " text=" + (($script:seenC | ? { $_ }) -join ',')
