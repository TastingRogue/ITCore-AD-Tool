# The e-mail address selector of the Onboarding tab, with the real window and the real background runner.
# The directory is faked inside the runspace: jane.doe@acme.org already exists.
$Main_Window.Left = -10000; $Main_Window.Top = -10000; $Main_Window.Show(); $Main_Window.UpdateLayout()
$Global:ITCoreBackgroundSkipAd = $true
$Global:ITCoreBackgroundInit = @'
function Get-ADUser { param($Filter, $Properties, $ResultSetSize)
    # $Mail, $Upn and $Sam are the variables of the function that asked (dynamic scope)
    if ($Mail -eq 'jane.doe@acme.org') { return [pscustomobject]@{ SamAccountName = 'jane.doe'; UserPrincipalName = 'jane.doe@acme.org' } }
    if ($Sam -eq 'jdoe') { return [pscustomobject]@{ SamAccountName = 'jdoe' } }
    return $null
}
'@
function Pump($ms) { $sw = [Diagnostics.Stopwatch]::StartNew(); while ($sw.ElapsedMilliseconds -lt $ms) { $Main_Window.Dispatcher.Invoke([Action]{}, 'ApplicationIdle'); Start-Sleep -Milliseconds 30 } }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
$MainTabs.SelectedItem = $Onboarding_Tab

$out += "hint=" + $Onboarding_Name_Hint.Text
$out += "combo before: enabled=" + $Onboarding_Mail_Choice.IsEnabled + " items=" + $Onboarding_Mail_Choice.Items.Count

# a name that cannot be read
$Onboarding_TxtBox.Text = 'Madonna'; Update-OnboardingOptions
$out += "one word -> status='" + $Onboarding_Mail_Status.Content + "'"

# a real name: options appear in the background
$Onboarding_TxtBox.Text = 'Jane Doe'
$t0 = Get-Date; Update-OnboardingOptions; $ms = ((Get-Date) - $t0).TotalMilliseconds
$out += ("returned in {0:N0} ms; status='{1}'" -f $ms, $Onboarding_Mail_Status.Content)
Pump 5000
$items = @($Onboarding_Mail_Choice.Items)
$out += "options=" + $items.Count + " -> " + (($items | % { ($_.Content -replace '\s+', ' ') + $(if ($_.IsEnabled) { '' } else { ' [disabled]' }) }) -join ' | ')
$sel = $Onboarding_Mail_Choice.SelectedItem
$out += "selected=" + $(if ($sel) { $sel.Tag.Mail + " sam=" + $sel.Tag.Sam } else { '(none)' }) + " enabled=" + $Onboarding_Mail_Choice.IsEnabled
$out += "status after='" + $Onboarding_Mail_Status.Content + "'"

# editing the name throws the options away
$Onboarding_TxtBox.Text = 'Jane Doex'
$out += "after editing: items=" + $Onboarding_Mail_Choice.Items.Count + " enabled=" + $Onboarding_Mail_Choice.IsEnabled

# a Spanish name with a comma
$Onboarding_TxtBox.Text = 'María José, de la Cruz López'
Update-OnboardingOptions; Pump 5000
$out += "spanish -> " + (($Onboarding_Mail_Choice.Items | % { $_.Tag.Mail + '/' + $_.Tag.Sam }) -join ' | ')

# the button without a choice asks for one instead of creating
$Onboarding_TxtBox.Text = 'Nuevo Nombre'
$toastsBefore = [ITCore.UI.Dialogs]::ActiveToasts.Count
Click $Check_Onboarding_btn
$out += "button without options -> new toasts=" + ([ITCore.UI.Dialogs]::ActiveToasts.Count - $toastsBefore) + " busy=" + (Test-ITCoreBackgroundBusy -Key 'naming')
Pump 4000

# the picture
function Snap($w, $path) {
    $w.UpdateLayout(); $w.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap([int]$w.ActualWidth, [int]$w.ActualHeight, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($w)
    $e = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $e.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create($path); $e.Save($fs); $fs.Close()
}
$Onboarding_TxtBox.Text = 'Jane Doe'; Update-OnboardingOptions; Pump 5000
$Main_Window.Height = 560
Snap $Main_Window "$env:TEMP\shots\naming.png"
