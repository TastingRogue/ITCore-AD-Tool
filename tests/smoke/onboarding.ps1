# Onboarding form -> spec. Uses the real controls and handlers of ITCore.ps1.
$Main_Window.Left = -10000; $Main_Window.Top = -10000; $Main_Window.Show(); $Main_Window.UpdateLayout()

$User_Info_Country.SelectedIndex = 0
$out += "country=" + $User_Info_Country.SelectedItem.Content + " group=" + ($User_Org_Group.Items -join ',')
$User_Org_Company.SelectedItem = 'Acme Mexico'
$User_Org_Department.SelectedIndex = 1
$User_Org_Title.SelectedIndex = 0
$User_Info_City.Text = 'Leon'; $User_Info_Street.Text = 'Calle 1'; $User_Info_State.Text = 'GTO'; $User_Info_Zip.Text = '37000'; $User_Info_Mobile.Text = ''

$Global:ITCoreBackgroundSkipAd = $true
$cand = (Get-ITCoreNameOptions -FullName 'Jose Perez' -Settings (Get-ITCoreNamingSettings))[0]
$out += "candidate=" + $cand.Sam + " / " + $cand.Mail
$pw = New-ITCoreInitialPassword -Length 14 -Prefix ([string]$Global:Config.onboarding.initialPasswordPrefix)
$spec = Get-OnboardingSpec -Option $cand -Password $pw
$out += "spec name='" + $spec.Name + "' sam=" + $spec.Sam + " mail=" + $spec.Mail + " path=" + $spec.Path
$out += "group=" + $spec.GroupDn + " manager=" + $spec.ManagerName
$out += "attrs=" + (($spec.Attributes.Keys | Sort-Object) -join ',')
$out += "office=" + $spec.Attributes.physicalDeliveryOfficeName + " dept=" + $spec.Attributes.department + " company=" + $spec.Attributes.company
$out += "password length=" + $pw.Plain.Length + " prefix=" + $pw.Plain.StartsWith([string]$Global:Config.onboarding.initialPasswordPrefix)

# UK: no address fields
$User_Info_Country.SelectedIndex = 2
$spec2 = Get-OnboardingSpec -Option $cand -Password $pw
$out += "UK attrs has StreetAddress=" + $spec2.Attributes.ContainsKey('StreetAddress') + " noAddress=" + (Test-CountryNoAddress)

# creation in dry-run never reaches AD
$Global:ITCoreDryRun = $true
Start-OnboardingCreate $cand
$out += "dry-run calls=" + (($script:FakeCalls | ? { $_ -like 'New-ADUser*' }) -join ',') + " toasts=" + [ITCore.UI.Dialogs]::ActiveToasts.Count
