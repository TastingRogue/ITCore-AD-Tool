# Offboarding screen: ticked boxes -> steps -> one summary -> results. The AD work is replaced by a recorder.
$Main_Window.Left = -10000; $Main_Window.Top = -10000; $Main_Window.Show(); $Main_Window.UpdateLayout()
$script:Rec = @{}
function Invoke-ITCoreOffboarding { param($User, $Steps)
    $script:Rec.User = $User; $script:Rec.Steps = @($Steps)
    @($Steps | ForEach-Object { [pscustomobject]@{ Step = $_; Status = $(if ($_ -eq 'slack') { 'Error' } else { 'Done' }); Detail = "detail of $_" } }) }

$Global:Get_Offboarding_User_Infos = [pscustomobject]@{ SamAccountName = 'jane.doe'; UserPrincipalName = 'jane.doe@acme.org'; Mail = 'jane.doe@acme.org'; Enabled = 'True' }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }

# 1. nothing ticked
[ITCore.UI.Dialogs]::AutoAnswer = 'Affirmative'
Click $User_Enable_Account
$out += "nothing ticked -> steps called=" + ($script:Rec.Steps.Count) + " toast=" + [ITCore.UI.Dialogs]::ActiveToasts.Count

# 2. tick some
$Remove_AD_User.IsChecked = $true; $Remove_AD_Computer.IsChecked = $true; $Remove_Office.IsChecked = $true; $Lock_Slack.IsChecked = $true; $Lock_Redmine.IsChecked = $true
Click $User_Enable_Account
$out += "steps=" + ($script:Rec.Steps -join ',') + " sam=" + $script:Rec.User.Sam + " upn=" + $script:Rec.User.Upn
$out += "report title=" + [ITCore.UI.Dialogs]::LastModalTitle
$out += "report text=" + ([ITCore.UI.Dialogs]::LastModalMessage -replace "`n",' / ')

# 3. cancel at the summary
$script:Rec.Steps = @(); [ITCore.UI.Dialogs]::AutoAnswer = 'Negative'
Click $User_Enable_Account
$out += "cancelled -> steps called=" + ($script:Rec.Steps.Count) + " last modal=" + [ITCore.UI.Dialogs]::LastModalTitle

# 4. disabled account -> enable branch
$script:Rec.Steps = @()
function Enable-ITCoreEmployee { param($User) $script:Rec.Enabled = $User }
$Global:Get_Offboarding_User_Infos.Enabled = 'False'; [ITCore.UI.Dialogs]::AutoAnswer = 'Affirmative'
Click $User_Enable_Account
$out += "enable branch -> enabled user=" + $script:Rec.Enabled + " offboarding called=" + $script:Rec.Steps.Count

# 5. summary text lists the steps in words
$Global:Get_Offboarding_User_Infos.Enabled = 'True'; $script:Rec.Steps = @()
Click $User_Enable_Account
$out += "summary has words=" + ([ITCore.UI.Dialogs]::LastModalMessage -match 'Disable the AD account')

$Preserve_Mailbox.Visibility = 'Visible'
$Preserve_Mailbox.IsChecked = $true
$Remove_Office.IsChecked = $true
Click $User_Enable_Account
if ($script:Rec.Steps -contains 'office365' -or $script:Rec.Steps -notcontains 'mailbox') { throw 'Mailbox preservation selected an unsafe license action.' }
$Global:Get_Offboarding_User_Infos.Enabled = $false
$script:Rec.Enabled = $null
Click $User_Enable_Account
if (($script:Rec.Steps -join ',') -ne 'mailbox' -or $script:Rec.Enabled) { throw 'Mailbox preservation must work on a disabled user without enabling AD.' }
$out += 'Mailbox preservation keeps licenses and works for a disabled user.'
