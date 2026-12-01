param([string]$Xaml, [string]$Out, [string]$Theme = 'light', [int]$Tab = -1, [int]$W = 0, [int]$H = 0, [switch]$Bool, [switch]$ExpandAll)
$root = Split-Path $PSScriptRoot -Parent
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
$text = Get-Content $Xaml -Raw -Encoding UTF8
$text = $text.Replace('{{ROOT}}', $root).Replace('{{THEME}}', $Theme)
$xml = New-Object System.Xml.XmlDocument; $xml.LoadXml($text)
$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xml))
if ($W) { $win.Width = $W }; if ($H) { $win.Height = $H }
$win.WindowStartupLocation = 'Manual'; $win.Left = -10000; $win.Top = -10000; $win.ShowInTaskbar = $false
if ($Bool) { foreach ($n in 'IsEnabled_Value','Locked_Value','IsPWDExpired_Value') { $c = $win.FindName($n); if ($c) { $c.Content = ($n -ne 'IsEnabled_Value') -eq $false } } }
$win.Show()
if ($Tab -ge 0) { foreach ($tc in @($win.FindName('MainTabs'))) { if ($tc) { $tc.SelectedIndex = $Tab } } }
if ($ExpandAll) { function Walk($o) { if ($o -is [System.Windows.Controls.Expander]) { $o.IsExpanded = $true }; foreach ($c in [System.Windows.LogicalTreeHelper]::GetChildren($o)) { if ($c -is [System.Windows.DependencyObject]) { Walk $c } } }; Walk $win }
$win.UpdateLayout(); $win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
$w = [int]$win.ActualWidth; $h = [int]$win.ActualHeight
$rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
$rtb.Render($win)
$enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
$fs = [IO.File]::Create($Out); $enc.Save($fs); $fs.Close(); $win.Close()
"rendered ${w}x${h} -> $Out"

