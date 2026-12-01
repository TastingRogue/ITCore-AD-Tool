# Activity log tab on the real window. Writes a few entries to the real log first.
$Main_Window.Left = -10000; $Main_Window.Top = -10000; $Main_Window.Show(); $Main_Window.UpdateLayout()
function Pump($ms) { $sw = [Diagnostics.Stopwatch]::StartNew(); while ($sw.ElapsedMilliseconds -lt $ms) { $Main_Window.Dispatcher.Invoke([Action]{}, 'ApplicationIdle'); Start-Sleep -Milliseconds 30 } }
function Snap($w, $path) {
    $w.UpdateLayout(); $w.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap([int]$w.ActualWidth, [int]$w.ActualHeight, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($w)
    $e = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $e.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create($path); $e.Save($fs); $fs.Close()
}
New-Item -ItemType Directory -Force "$env:TEMP\shots" | Out-Null
$Main_Window.Height = 700
Write-ITCoreLog -Level AUDIT -Message 'Disable user : smoke.jane : OK'
Write-ITCoreLog -Level WARN -Message 'Slack: 2 matches for smoke.jane@x.org'
Write-ITCoreLog -Level ERROR -Message 'Unlock : smoke.bob : Access denied'
Write-ITCoreLog -Level INFO -Message 'Smoke marker'
$MainTabs.SelectedItem = $Log_Tab; Pump 400
$rows = @($Log_Grid.ItemsSource)
$out += "opened tab -> rows>=4: " + ($rows.Count -ge 4) + " first='" + $rows[0].Message + "' status='" + $Log_Status.Content + "'"
$Log_Group.SelectedIndex = 2; Pump 100
$out += "problems -> levels=" + ((@($Log_Grid.ItemsSource) | % Level | Sort-Object -Unique) -join ',')
$Log_Group.SelectedIndex = 0; $Log_Filter.Text = 'smoke.jane'; Pump 100
$out += "filter smoke.jane -> shown=" + @($Log_Grid.ItemsSource).Count + " status='" + $Log_Status.Content + "'"
$Log_Filter.Text = 'no-such-text-zzz'; Pump 100
$out += "no match -> shown=" + @($Log_Grid.ItemsSource).Count + " empty=" + $Log_Empty.Visibility
$Log_Filter.Text = ''; Pump 100
$MainTabs.SelectedItem = $Log_Tab; Pump 200
Snap $Main_Window "$env:TEMP\shots\log-data.png"
