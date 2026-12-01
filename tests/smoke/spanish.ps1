# Spanish UI: translate the real windows and take pictures of them.
$Main_Window.Left = -10000; $Main_Window.Top = -10000; $Main_Window.Show(); $Main_Window.UpdateLayout()
$out += "idioma activo=" + $Global:ITCoreLanguage
$out += "titulo pestanas=" + (($MainTabs.Items | ? { $_.Visibility -eq 'Visible' } | % { $_.Header }) -join ' | ')
$out += "boton Run=" + $Report_Run_btn.Content.Children[1].Text + " ; Export=" + $Report_Export_btn.Content.Children[1].Text
$out += "estado informe=" + $Report_Status.Content
$out += "Expander=" + $Expander_Basic.Header + " / " + $Onboarding_User_Information.Header
$out += "Login boton=" + $btn_Login.Content + " ; About=" + $About_Version.Content
$out += "check_all=" + $Check_All.Content

function Snap($w, $path, $tab) {
    if ($null -ne $tab) { $MainTabs.SelectedIndex = $tab }
    $w.UpdateLayout(); $w.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap([int]$w.ActualWidth, [int]$w.ActualHeight, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($w)
    $e = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $e.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create($path); $e.Save($fs); $fs.Close()
}
$Main_Window.Height = 620
foreach ($x in $Expander_Basic) { $x.IsExpanded = $true }
Snap $Main_Window "$env:TEMP\shots\es-users.png" 0
$Offboarding_More_options.IsExpanded = $true
Snap $Main_Window "$env:TEMP\shots\es-off.png" 3
Snap $Main_Window "$env:TEMP\shots\es-reports.png" 5
$Login_Window.Left = -10000; $Login_Window.Top = -10000; $Login_Window.Show(); Snap $Login_Window "$env:TEMP\shots\es-login.png" $null
[ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, 'Success :-)', 'Account jane.doe has been successfully deleted')
$t = [ITCore.UI.Dialogs]::ActiveToasts[0]; $t.Left = -10000; $t.Top = -9000; $t.UpdateLayout(); Snap $t "$env:TEMP\shots\es-toast.png" $null
