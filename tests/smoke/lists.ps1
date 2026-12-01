# Onboarding lists tab on the real window. It SAVES the configuration, so run it with a copy:
#   .\tools\Smoke-Test.ps1 -Scenario tests\smoke\lists.ps1 -ConfigPath <copy of tests\smoke\smoke.config.json>
$Main_Window.Left = -10000; $Main_Window.Top = -10000; $Main_Window.Show(); $Main_Window.UpdateLayout()
function Pump($ms) { $sw = [Diagnostics.Stopwatch]::StartNew(); while ($sw.ElapsedMilliseconds -lt $ms) { $Main_Window.Dispatcher.Invoke([Action]{}, 'ApplicationIdle'); Start-Sleep -Milliseconds 30 } }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))); Pump 150 }
function Snap($w, $path) {
    $w.UpdateLayout(); $w.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap([int]$w.ActualWidth, [int]$w.ActualHeight, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($w)
    $e = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $e.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create($path); $e.Save($fs); $fs.Close()
}
New-Item -ItemType Directory -Force "$env:TEMP\shots" | Out-Null
if ($env:ITCORE_CONFIG -like '*tests\smoke\smoke*config.json') { $out += 'REFUSED: run this scenario with -ConfigPath <a copy>, it saves the file'; return }
$backups = Join-Path (Split-Path $env:ITCORE_CONFIG -Parent) 'backups'
$MainTabs.SelectedItem = $Lists_Tab; Pump 300
$out += "loaded: countries=" + $Lists_Countries.Items.Count + " companies=" + $Lists_Companies.Items.Count + " departments=" + $Lists_Departments.Items.Count + " enabled=" + $Lists_Enabled.IsChecked + " mail options=" + ($Lists_Mail_Options.Items -join ',')
# pick a country: its form is filled
$Lists_Countries.SelectedItem = 'Mexico'; Pump 100
$out += "country form: code=" + $Lists_Country_Code.Text + " group=" + $Lists_Country_Group.Text + " companies=" + (($Lists_Country_Companies.SelectedItems | % { $_ }) -join '|')
# add a department; text still typed in the add boxes counts
Click $Lists_Department_New_btn
$Lists_Department_Code.Text = 'HR'; $Lists_Manager_Text.Text = 'Ana Boss'; $Lists_Title_Text.Text = 'Recruiter'
Click $Lists_Department_Save_btn; Pump 300
$out += "after add: departments in program=" + (@($Global:Config.onboarding.departments).code -join ',') + " onboarding combo=" + (($User_Org_Department.Items | % { $_.Content }) -join ',') + " selected=" + $Lists_Departments.SelectedItem
$out += "backup files=" + @(Get-ChildItem $backups -Filter '*.json' -ErrorAction SilentlyContinue).Count
# edit it
$Lists_Manager_Text.Text = 'Bob Lead'; Click $Lists_Manager_Add_btn
Click $Lists_Department_Save_btn; Pump 300
$hr = @($Global:Config.onboarding.departments | ? { $_.code -eq 'HR' })[0]
$out += "after edit: HR managers=" + ($hr.managers -join ',')
# a duplicate is refused and nothing changes
Click $Lists_Department_New_btn
$Lists_Department_Code.Text = 'it'; $Lists_Manager_Text.Text = 'X'; $Lists_Title_Text.Text = 'Y'
Click $Lists_Department_Save_btn; Pump 200
$out += "duplicate: departments=" + @($Global:Config.onboarding.departments).Count + " toast shown=" + ([ITCore.UI.Dialogs]::ActiveToasts.Count -gt 0)
# delete a company: countries lose it
[ITCore.UI.Dialogs]::AutoAnswer = [ITCore.UI.DialogChoice]::Affirmative
$Lists_Companies.SelectedItem = 'Acme Remote'; Pump 100
Click $Lists_Company_Delete_btn; Pump 300
$out += "after delete: companies=" + (@($Global:Config.onboarding.companies).name -join ',') + " | MX companies=" + (@($Global:Config.onboarding.countries | ? { $_.code -eq 'MX' })[0].companies -join ',')
[ITCore.UI.Dialogs]::AutoAnswer = $null
# e-mail formats
$Lists_Mail_Pattern.Text = '{f}.{last}'; Update-ListsMailPreview
$out += "preview: " + $Lists_Mail_Preview.Text
Click $Lists_Mail_AddOption_btn
$Lists_Mail_Options.SelectedIndex = 3; Click $Lists_Mail_Up_btn
Click $Lists_Mail_Save_btn; Pump 300
$out += "mail options now=" + ($Global:Config.onboarding.naming.options -join ',')
$Lists_Mail_Pattern.Text = '{nope}'; Click $Lists_Mail_AddOption_btn
$out += "bad pattern kept out: " + ($Lists_Mail_Options.Items -join ',')
# the file on disk loads again
$out += "file valid: " + ((Import-ITCoreConfig).onboarding.departments.Count -gt 0)
$MainTabs.SelectedItem = $Lists_Tab; Pump 200
Snap $Main_Window "$env:TEMP\shots\lists-data.png"
