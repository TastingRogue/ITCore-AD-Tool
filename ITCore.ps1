param(
    [string]$Restart,
    [switch]$Demo
)

$Global:ITCoreRoot = $PSScriptRoot
$Global:ITCoreDemo = [bool]$Demo
Set-Location -Path $Global:ITCoreRoot

[System.Reflection.Assembly]::LoadWithPartialName('System.Windows.Forms')  				| out-null
[System.Reflection.Assembly]::LoadWithPartialName('System.Drawing')        				| out-null
[System.Reflection.Assembly]::LoadWithPartialName('presentationframework') 				| out-null
[System.Reflection.Assembly]::LoadWithPartialName('WindowsFormsIntegration')            | out-null

Add-Type -ReferencedAssemblies PresentationFramework, PresentationCore, WindowsBase, System.Xaml -Path (Join-Path $PSScriptRoot 'src\UI\Dialogs.cs'), (Join-Path $PSScriptRoot 'src\UI\Translator.cs')
Import-Module -Name ".\resources\New-WPFMassageBox.psm1"

# Load configuration (domain, OUs, integrations). Secrets come from the DPAPI store.
. (Join-Path $Global:ITCoreRoot 'src\Core\Config.ps1')
. (Join-Path $Global:ITCoreRoot 'src\Integrations\Custom.ps1')
. (Join-Path $Global:ITCoreRoot 'src\AD\Naming.ps1')
try {
    if ($Global:ITCoreDemo) {
        . (Join-Path $Global:ITCoreRoot 'src\AD\Demo.ps1')
        $Global:Config = New-ITCoreDemoConfig
        $Global:ITCoreDemoDirectory = New-ITCoreDemoDirectory
        $Global:ITCoreDemoLog = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
        $Global:Admin_User_Name = 'Demo Operator'
        $Global:ITCoreRole = 'admin'
    }
    else { $Global:Config = Import-ITCoreConfig }
}
catch {
    [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, "ITCore - Configuration", 'OK', 'Error') | Out-Null
    exit
}
$Global:MailSuffix = '@' + $Global:Config.domain.emailDomain

. (Join-Path $Global:ITCoreRoot 'src\Core\Logging.ps1')
. (Join-Path $Global:ITCoreRoot 'src\Core\Auth.ps1')
. (Join-Path $Global:ITCoreRoot 'src\Core\Version.ps1')
. (Join-Path $Global:ITCoreRoot 'src\Core\I18n.ps1')
. (Join-Path $Global:ITCoreRoot 'src\AD\Actions.ps1')
. (Join-Path $Global:ITCoreRoot 'src\AD\Onboarding.ps1')
. (Join-Path $Global:ITCoreRoot 'src\AD\Bulk.ps1')
. (Join-Path $Global:ITCoreRoot 'src\Reports\Reports.ps1')
. (Join-Path $Global:ITCoreRoot 'src\Integrations\Slack.ps1')
. (Join-Path $Global:ITCoreRoot 'src\Integrations\M365.ps1')
. (Join-Path $Global:ITCoreRoot 'src\AD\Offboarding.ps1')
. (Join-Path $Global:ITCoreRoot 'src\AD\Search.ps1')
. (Join-Path $Global:ITCoreRoot 'src\AD\Lookup.ps1')
. (Join-Path $Global:ITCoreRoot 'src\Core\Background.ps1')
. (Join-Path $Global:ITCoreRoot 'src\Core\UiState.ps1')
. (Join-Path $Global:ITCoreRoot 'src\Core\LogViewer.ps1')
. (Join-Path $Global:ITCoreRoot 'src\Core\ListsEditor.ps1')
. (Join-Path $Global:ITCoreRoot 'src\UI\Accessibility.ps1')
# Files the background runspace loads (everything an AD query needs, nothing about windows)
$Global:ITCoreBackgroundFiles = @('src\Core\Logging.ps1', 'src\Core\Auth.ps1', 'src\Core\Config.ps1', 'src\Integrations\Custom.ps1', 'src\Core\Version.ps1', 'src\AD\Actions.ps1', 'src\AD\Bulk.ps1', 'src\AD\Onboarding.ps1', 'src\Reports\Reports.ps1', 'src\AD\Search.ps1', 'src\AD\Lookup.ps1', 'src\AD\Naming.ps1')
. (Join-Path $Global:ITCoreRoot 'src\Core\Requirements.ps1')

# Startup requirements: blocking problems stop here with a clear message, warnings go to the log.
$Global:StartupChecks = Test-ITCoreRequirements -SkipConfig -SkipDirectory:$Global:ITCoreDemo
$Global:StartupFailures = @($Global:StartupChecks | Where-Object { -not $_.Ok -and $_.Severity -eq 'Error' })
foreach ($w in @($Global:StartupChecks | Where-Object { -not $_.Ok -and $_.Severity -eq 'Warning' })) { Write-ITCoreLog -Level WARN -Message "Requirement: $($w.Name) - $($w.Detail)" }
if ($Global:StartupFailures.Count -gt 0) {
    $msg = "ITCore cannot start:`n`n" + (Format-ITCoreRequirements -Checks $Global:StartupFailures)
    Write-ITCoreLog -Level ERROR -Message ($msg -replace '\s+', ' ')
    [System.Windows.Forms.MessageBox]::Show($msg, "ITCore - Requirements", 'OK', 'Error') | Out-Null
    exit
}
if (-not $Global:ITCoreDemo) { Remove-ITCoreOldLogs -KeepDays 30 }
$Global:ITCoreLanguage = Initialize-ITCoreLanguage -Setting ([string]$Global:Config.organization.language)
Write-ITCoreLog -Message "Language: $($Global:ITCoreLanguage)"

# Dry-run: every AD action is logged but nothing is changed (config: safety.dryRun)
$Global:ITCoreDryRun = ($Global:Config.safety.dryRun -eq $true)
Write-ITCoreLog -Message ("ITCore started (dry-run: {0})" -f $Global:ITCoreDryRun)
[System.Windows.Forms.Application]::EnableVisualStyles()

If ($Restart -ne "") 
	{
		Start-Sleep 10
	}

$icon = New-Object System.Drawing.Icon (Join-Path $Global:ITCoreRoot 'resources\itcore.ico')

############################################################################################################
# 								Load Window
############################################################################################################
function LoadXml ($global:filename)
{
    # {{ROOT}} and {{THEME}} are replaced so the XAML can merge the theme files by absolute path.
    $text = [IO.File]::ReadAllText((Resolve-Path $filename).Path, [Text.Encoding]::UTF8)
    $themeName = if ($Global:Config.organization.theme -eq 'dark') { 'Dark' } else { 'Light' }
    $text = $text.Replace('{{ROOT}}', $Global:ITCoreRoot).Replace('{{THEME}}', $themeName)
    $XamlLoader = (New-Object System.Xml.XmlDocument)
    $XamlLoader.LoadXml($text)
    return $XamlLoader
}

# Load Login
$XamlLoginWindow=LoadXml(".\resources\Login.xaml")
$Reader=(New-Object System.Xml.XmlNodeReader $XamlLoginWindow)
$Login_Window=[Windows.Markup.XamlReader]::Load($Reader)

$XamlLoginWindow.SelectNodes("//*[@*[contains(translate(name(.),'n','N'),'Name')]]") | ForEach { New-Variable -Name $_.Name -Value $Login_Window.FindName($_.Name) -Force }

#Load AboutWindow
$XamlAboutWindow=LoadXml(".\resources\About.xaml")
$Reader=(New-Object System.Xml.XmlNodeReader $XamlAboutWindow)
$Window_About=[Windows.Markup.XamlReader]::Load($Reader)

$XamlAboutWindow.SelectNodes("//*[@*[contains(translate(name(.),'n','N'),'Name')]]") | ForEach { New-Variable -Name $_.Name -Value $Window_About.FindName($_.Name) -Force }

#Load MainWindow
$XamlMainWindow=LoadXml(".\resources\MainWindow.xaml")
$Reader=(New-Object System.Xml.XmlNodeReader $XamlMainWindow)
$Main_Window=[Windows.Markup.XamlReader]::Load($Reader)

$XamlMainWindow.SelectNodes("//*[@*[contains(translate(name(.),'n','N'),'Name')]]") | ForEach { New-Variable -Name $_.Name -Value $Main_Window.FindName($_.Name) -Force }


function Update-ITCoreWindowTitle {
    $title = [string]$Global:Config.organization.toolTitle
    if ($Global:ITCoreDemo) { $title += " " + (T "[DEMO - sample data]") }
    elseif ($Global:ITCoreDryRun) { $title += " " + (T "[DRY RUN - no changes are made]") }
    if ($Global:ITCoreRole -eq 'readonly') { $title += " " + (T "[READ-ONLY]") }
    if ($Global:ITCoreRole -eq 'delegated') { $title += " " + (T "[DELEGATED SUPPORT]") }
    $Main_Window.Title = $title
    foreach ($report in $Report_Type.Items | Where-Object Uid -eq 'deleted-accounts') {
        $report.Visibility = if (Test-ITCoreCanShowRecycleBin) { 'Visible' } else { 'Collapsed' }
        if ($report.Visibility -eq 'Collapsed' -and $Report_Type.SelectedItem -eq $report) { $Report_Type.SelectedIndex = 0 }
    }
}

[ITCore.UI.Dialogs]::ThemeSource = $Main_Window
# Branding and onboarding lists come from the configuration
Update-ITCoreWindowTitle
# Fills the Onboarding choices from the configuration. Called at start and again after the lists are edited.
function Initialize-OnboardingLists
{
    if ($Global:Config.onboarding.enabled -eq $true)
        {
            $User_Info_Country.Items.Clear()
            foreach ($c in @($Global:Config.onboarding.countries))
                {
                    $item = New-Object System.Windows.Controls.ComboBoxItem
                    $item.Content = $c.name
                    [void]$User_Info_Country.Items.Add($item)
                }
            $User_Org_Department.Items.Clear()
            foreach ($d in @($Global:Config.onboarding.departments))
                {
                    $item = New-Object System.Windows.Controls.ComboBoxItem
                    $item.Content = $d.code
                    [void]$User_Org_Department.Items.Add($item)
                }
            $Onboarding_TxtBox.IsEnabled = $true
            $Check_Onboarding_btn.IsEnabled = $true
        }
    else
        {
            $User_Info_Country.Items.Clear()
            $User_Org_Department.Items.Clear()
            $Onboarding_TxtBox.IsEnabled = $false
            $Check_Onboarding_btn.IsEnabled = $false
        }
}
Initialize-OnboardingLists

# Optional integrations: whatever this organization does not use is hidden, not just disabled.
$Global:CustomOffboardingChecks = @()
function Get-ITCoreCheckedCustom { return @($Global:CustomOffboardingChecks | Where-Object { $_.IsChecked -eq $true }) }

if (-not (Test-ITCoreIntegration 'redmine'))   { $Lock_Redmine.Visibility = 'Collapsed' }
if (-not (Test-ITCoreIntegration 'firewalls')) { $Remove_From_Firewall.Visibility = 'Collapsed' }
if (-not (Test-ITCoreIntegration 'slack'))     { $Lock_Slack.Visibility = 'Collapsed' }
if (-not (Test-ITCoreIntegration 'office365')) { $Remove_Office.Visibility = 'Collapsed'; $Office_Tab.Visibility = 'Collapsed' }
if ((Test-ITCoreIntegration 'office365') -and $Global:Config.integrations.office365.offboardingMailbox.enabled -eq $true) { $Preserve_Mailbox.Visibility = 'Visible' }
if ($Global:ITCoreDemo) {
    $Lists_Tab.Visibility = 'Collapsed'
    $Log_Folder_btn.Visibility = 'Collapsed'
}

# One checkbox per enabled custom integration that defines offboarding steps (kept before "Check All")
foreach ($ci in @(Get-ITCoreCustomIntegrations -WithOffboarding)) {
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = [string]$ci.label
    $cb.Tag = $ci
    $cb.Margin = '0,4,28,4'
    $cb.Add_Click({ param($sender, $e) if ($sender.IsChecked -eq $false) { $Check_All.IsChecked = $false } })
    $Offboarding_Options_Panel.Children.Insert([Math]::Max(0, $Offboarding_Options_Panel.Children.Count - 1), $cb)
    $Global:CustomOffboardingChecks += $cb
}

# Translate the static texts of the three windows (no-op for English)
foreach ($w in @($Main_Window, $Login_Window, $Window_About)) { Convert-ITCoreWindow -Window $w }

# Window initialization
$About_Version.Content = (T "Version") + ": " + $Global:ITCoreVersion
$About_Date.Content = (T "Release date") + ": " + $Global:ITCoreReleaseDate
$About_Name.Content = ((T "Author") + ": " + $Global:Config.organization.author)
$Global:File = '.\infos\' + $env:USERNAME + '.password'
$Global:File_User = '.\infos\' + $env:USERNAME + '.username'

################################################################################################################################"
# ACTIONS FROM THE SYSTRAY
################################################################################################################################"

# ----------------------------------------------------
# Part - Add the systray menu
# ----------------------------------------------------

# Create notifyicon, and right-click -> Exit menu
$Main_Tool_Icon = New-Object System.Windows.Forms.NotifyIcon
$Main_Tool_Icon.Text = $Global:Config.organization.trayText
$Main_Tool_Icon.Icon = $icon
$Main_Tool_Icon.Visible = -not $Global:ITCoreDemo

$Menu_About = New-Object System.Windows.Forms.MenuItem
$Menu_About.Text = "About"

$Menu_Restart_Tool = New-Object System.Windows.Forms.MenuItem
$Menu_Restart_Tool.Text = "Restart the tool (in 10secs)"

$Menu_Exit = New-Object System.Windows.Forms.MenuItem
$Menu_Exit.Text = "Exit"

$contextmenu = New-Object System.Windows.Forms.ContextMenu
$Main_Tool_Icon.ContextMenu = $contextmenu
$Main_Tool_Icon.contextMenu.MenuItems.AddRange($Menu_About)
$Main_Tool_Icon.contextMenu.MenuItems.AddRange($Menu_Restart_Tool)
$Main_Tool_Icon.contextMenu.MenuItems.AddRange($Menu_Exit)

# ---------------------------------------------------------------------
# Action when after a click on the systray icon
# ---------------------------------------------------------------------
$Main_Tool_Icon.Add_Click({
    if ($Global:ITCoreDemo) { return }
    if((test-path $File))
        {
            Initialize-ITCoreAdminCredential
            Update-ITCoreWindowTitle
            Clear_Users_Datas
            Clear_Offboarding_Datas
            Clear_Onboarding_Datas
            Clear_Computer_Datas			
            [System.Windows.Forms.Integration.ElementHost]::EnableModelessKeyboardInterop($Main_Window)

            If ($_.Button -eq [Windows.Forms.MouseButtons]::Left) {
                $Main_Window.WindowStartupLocation = "CenterScreen"	
                $Main_Window.Show()
                $Main_Window.Activate()	
            } 
        }
    else
        {
            [System.Windows.Forms.Integration.ElementHost]::EnableModelessKeyboardInterop($Login_Window)
            $Login_Window.Show()
            $Login_Window.Activate()	
            $Admin_User.Text = ""						
            $admin_password.password = ""
            #$Lock.Fill = 'Transparent'		
            
            If ((test-path $File_User))
                {
                    # $Admin_Account_Status.Content = "An admin account has already been setted"			
                    $Admin_User.Text = get-content $File_User		
                    $admin_password.password = ""									
                }
            Else
                {
                    If (test-path $File_User)
                        {
                            $Admin_User.Text = ""	
                        }	
                }
        }
})

############################################################################################################
# 								ACTION ON CLICK ON ABOUT
############################################################################################################

# ---------------------------------------------------------------------
# Action after clicking on About
# ---------------------------------------------------------------------

$Menu_About.Add_Click({
	$Window_About.Left = $([System.Windows.SystemParameters]::WorkArea.Width-$window_About.Width)
	$Window_About.Top = $([System.Windows.SystemParameters]::WorkArea.Height-$window_About.Height)
	$Window_About.Show()
	$Window_About.Activate()
	
	$Update_Info = Get-ITCoreUpdateInfo
	If ($Update_Info -and $Update_Info.Available)
		{
			$Main_Update_Status.Background = "Orange"
			$Update_Status_Label.Content = (T "A new version is available") + ": " + $Update_Info.Latest
			$Update_Status_Label.Foreground = "White"
			$Update_Status_Label.FontWeight="Bold"
			$Update_Status_Label.Fontsize = "12"
			$Update_Status_Label.Margin = "0,7,0,0"		
		}
})

# ----------------------------------------------------
# Part - About Window
# ----------------------------------------------------

# Close the window if it's double clicked
$window_About.Add_MouseDoubleClick({
	$window_About.Hide()
})

# Close the window if it loses focus
$window_About.Add_Deactivated({
	$window_About.Hide()
})

# ----------------------------------------------------
# Part - Exit
# ----------------------------------------------------

# When Exit is clicked, close everything and kill the PowerShell process
$Menu_Restart_Tool.add_Click({
	$Restart = "Yes"
	start-process -WindowStyle hidden powershell.exe ".\ITCore.ps1 '$Restart'" 	

	$Main_Tool_Icon.Visible = $false
	$Main_Window.Close()
	Stop-Process $pid	
 })
 

# ----------------------------------------------------
# Part - Exit
# ----------------------------------------------------

# When Exit is clicked, close everything and kill the PowerShell process
$Menu_Exit.add_Click({
    if((test-path $File))
        {
            Remove-Item -Path $File
        }
	$Main_Tool_Icon.Visible = $false
	$Main_Window.Close()
	Stop-Process $pid
 })

 # ----------------------------------------------------
# Part - Main action 
# ----------------------------------------------------		

if (-not $Global:ITCoreDemo) {
If (test-path "C:\Windows\System32\WindowsPowerShell\v1.0\Modules\ActiveDirectory")
{
    [void][System.Reflection.Assembly]::LoadWithPartialName("System.Windows.Forms")

    If ((Get-Module ActiveDirectory) -eq $null)
    {
        Try
            {
                Import-Module ActiveDirectory -ErrorAction Stop -warningvariable ModuleError
                If ($ModuleError -ne $null)
                    {
                        [System.Windows.Forms.MessageBox]::Show("$ModuleError")									
                        exit
                    }
            }
        Catch
            {
                [System.Windows.Forms.MessageBox]::Show("Error while importig AD module")		
                exit
            }
    }
}
Else
{
    [System.Windows.Forms.MessageBox]::Show("ActiveDirectory module has not been found.")	
    exit
}
}

############################################################################################################
# 								Functions
############################################################################################################

#Function to Store the credentials
function Set-Credential ($User_Name, [SecureString] $User_Password)
{

    try
        {
            $p_StorePath = ".\infos"
            $p_UserNamePath = [String]::Format("{0}\{1}.username", $p_StorePath, $User_Name)
            $p_PasswordPath = [String]::Format("{0}\{1}.password", $p_StorePath, $User_Name)

            $User_Name | Out-File $p_UserNamePath -Force
            $User_Password | ConvertFrom-SecureString | Out-File $p_PasswordPath -Force

            $Global:File = '.\infos\' + $Admin_User.Text + '.password'
            $Global:File_User = '.\infos\' + $Admin_User.Text + '.username'

            return New-Object -TypeName System.Management.Automation.PSCredential -ArgumentList $Admin_User_Name, (Get-Content $p_PasswordPath | ConvertTo-SecureString)
        }
    catch
        {
            Write-Host -BackgroundColor Black -ForegroundColor Red "Get-StoredCredential: $($_.Exception.Message)"
        }
}

$btn_Login.Add_Click({
    if ($Global:ITCoreDemo) { return }
	$User_Name = $Admin_User.Text.ToString()
    $User_Password = $admin_password.Password
    $Global:Admin_User_Name = $User_Name

    # If there is no user name in the textbox
	If (($Admin_User.Text) -eq "")
        {
            $Admin_User.BorderBrush = "Red"		
        }
    else
        {
            $Admin_User.BorderBrush = "#89000000" 
        }
        
    # If there is no password in the passwordbox		
    If (($Admin_Password.Password) -eq "")
        {
            $Admin_Password.BorderBrush = "Red"	
        }
    else
        {
            $Admin_Password.BorderBrush = "#89000000" 
        }

    if(($Admin_User.Text) -ne "" -and ($admin_password.Password) -ne "")
        {
            $User_Password = $User_Password | ConvertTo-SecureString -AsPlainText -Force
            $Creds = [pscredential]::new($User_Name, $User_Password)
            
            try
                {
                    $Check_Admin_User = Get-ADUser -Identity $Admin_User_Name -Credential $Creds -ErrorAction Stop
                }
            catch
                {
                    $WarningParams = @{
                        Title = "WARNING"
                        TitleFontSize = 20
                        TitleBackground = 'Orange'
                        TitleTextForeground = 'Black'
                    }
                    New-WPFMessageBox @WarningParams -Content "Could not authenticate $Admin_User_Name with Active Directory."
                    return
                }

            If ($Check_Admin_User -eq $null)
                { 
                    return
                }
            Else
                {
                    #Check if User is an IT menber
                    try {
                        $Login_Role = Get-ITCoreRole -UserSid $Check_Admin_User.SID.Value `
                            -AdminSids (Get-ITCoreGroupSids -Group $Global:Config.access.adminGroup -Credential $Creds) `
                            -ReadOnlySids (Get-ITCoreGroupSids -Group $Global:Config.access.readOnlyGroup -Credential $Creds) `
                            -DelegatedSids (Get-ITCoreGroupSids -Group $Global:Config.access.delegated.group -Credential $Creds)
                    }
                    catch {
                        [ITCore.UI.Dialogs]::ShowMessageAsync($Login_Window, "Warning", $_.Exception.Message)
                        return
                    }

                    if($Login_Role -ne 'none')
                        {
                            Try
                                {	
                                    $Global:File = '.\infos\' + $Admin_User.Text + '.password'
                                    $Global:File_User = '.\infos\' + $Admin_User.Text + '.username'

                                    $env:Test_Admin_Account = "True"
                                    Save-ITCoreRole -UserName $Admin_User.Text -Role $Login_Role
                                    if (-not (Set-Credential $User_Name $User_Password)) { throw 'Could not save the authenticated credential.' }
                                    $Global:ITCoreRole = $Login_Role
                                    Update-ITCoreWindowTitle						
                                    #Message										
                                    <#$Params = @{
                                        Title = "SUCCESS"
                                        TitleFontSize = 20
                                        TitleBackground = 'Green'
                                        TitleTextForeground = 'Black'
                                    }
                                    New-WPFMessageBox @Params -Content "Success User login." #>
        
                                    Clear_Users_Datas
                                    Clear_Offboarding_Datas
                                    Clear_Onboarding_Datas
                                    Clear_Computer_Datas 
                                
                                
                                    [System.Windows.Forms.Integration.ElementHost]::EnableModelessKeyboardInterop($Main_Window)
                                    
                                    $Main_Window.WindowStartupLocation = "CenterScreen"
                                    Restore-WindowState
                                    $Login_Window.Hide()	
                                    $Main_Window.Show()
                                    $Main_Window.Activate()  
                                }
                            Catch 
                                {
                                    $env:Test_Admin_Account = "False"	
                                    remove-item $File -force

                                    $WarningParams = @{
                                        Title = "WARNING"
                                        TitleFontSize = 20
                                        TitleBackground = 'Orange'
                                        TitleTextForeground = 'Black'
                                    }		
                                    New-WPFMessageBox @WarningParams -Content "User password has not been setted successfully.
                                    
                                    Check user name or password."			
                                }
                        }
                    else
                        {
                            $WarningParams = @{
                                Title = "WARNING"
                                TitleFontSize = 20
                                TitleBackground = 'Orange'
                                TitleTextForeground = 'Black'
                            }		
                            New-WPFMessageBox @WarningParams -Content "User is not an IT member!"
                        }	
                }
        }
})

########################################################################################################################################################################################################	
#*******************************************************************************************************************************************************************************************************
#																						MAIN FUNCTIONS
#*******************************************************************************************************************************************************************************************************
########################################################################################################################################################################################################

# ----------------------------------------------------------------------
# Part - Function for the warning part
# ----------------------------------------------------------------------	

# Warning initialization

Function Warning_Office_Block {

    $Office_Warning_Label.Foreground = "#DC2626"
    $Office_Warning_Label.FontSize = "16"
    
    $Office_Warning_Block.Visibility = "Visible"
    $Office_DatagGrid_MultiUsers.Visibility = "Visible"

    $Office_Warning.IsExpanded = $True

    $Office_Block_OK.Visibility = "Collapsed"
	$Office_Block_KO.Visibility = "Visible"

    $Office_Expander_Selection_Block.Visibility = "Visible"	
		
	$Office_Basic.IsExpanded = $False
}
Function Warning_Offboarding_Block
	{
		$Offboarding_Warning_Label.Foreground = "#DC2626"
		$Offboarding_Warning_Label.FontSize = "16"
	
		$Offboarding_Warning_Block.Visibility = "Visible"					
	
		$Offboarding_Warning.IsExpanded = $True										
	
		$Offboarding_Block_OK.Visibility = "Collapsed"
		$Offboarding_Block_KO.Visibility = "Visible"
		
		$Offboarding_Expander_Selection_Block.Visibility = "Visible"	
		
		$Offboarding_Basic.IsExpanded = $False
    }
Function Warning_Onboarding_Block
	{
        $Onboarding_Block_KO.Visibility = "Visible"
        $Onboarding_Block_OK.Visibility = "Collapsed"
        if($User_Info_Street.Text -eq "")
            {
                $User_Info_Street.Borderbrush = "Red"
            }
        else{
                $User_Info_Street.Borderbrush = "Gray"    
            }
        if($User_Info_City.Text -eq "")
            {
                $User_Info_City.Borderbrush = "Red"
            }
        else{
                $User_Info_City.Borderbrush = "Gray"
            }
        if($User_Info_State.Text -eq "")
            {
                $User_Info_State.Borderbrush = "Red"
            }
        else{
                $User_Info_State.Borderbrush = "Gray"
            }
        if($User_Info_Zip.Text -eq "")
            {
                $User_Info_Zip.Borderbrush = "Red"
            }
        else{
            $User_Info_Zip.Borderbrush = "Gray"
            }
        if($User_Info_Notes.Text -eq "")
            {
                $User_Info_Notes.Borderbrush = "Red"
            }
        else{
                $User_Info_Notes.Borderbrush = "Gray"
            }
        if($User_Info_Mobile.Text -eq "")
            {
                $User_Info_Mobile.Borderbrush = "Red"
            }
        else{
                $User_Info_Mobile.Borderbrush = "Gray"
            }
        if ($User_Info_Country.SelectedIndex -eq -1)
            {
                $User_Info_Country.Borderbrush = "Red"
                $User_Org_Company.Borderbrush = "Red"
                $User_Org_Group.Borderbrush = "Red"
                $User_Org_Office.Borderbrush = "Red"
            }
        else
            {
                $User_Org_Group.Borderbrush = "Gray"
                $User_Info_Country.Borderbrush = "Gray"
                if ($User_Org_Company.SelectedIndex -eq -1) 
                    {
                        $User_Org_Company.Borderbrush = "Red"
                        $User_Org_Office.Borderbrush = "Red"
                    }
                else{
                        $User_Org_Company.Borderbrush = "Gray"
                        $User_Org_Office.Borderbrush = "Gray"
                    }
            }

        if ($User_Org_Department.SelectedIndex -eq -1)
            {
                $User_Org_Department.Borderbrush = "Red"
                $User_Org_Manager.Borderbrush = "Red"
                $User_Org_Title.Borderbrush = "Red"
            }
        else
            {
                $User_Org_Manager.Borderbrush = "Gray"
                $User_Org_Department.Borderbrush = "Gray"
                if ($User_Org_Title.SelectedIndex -eq -1) {
                    $User_Org_Title.Borderbrush = "Red"
                }
            else{
                    $User_Org_Title.Borderbrush = "Gray"    
                }
            }

    }
    
Function Disable_Warning_Offboarding_Block
	{
		$Offboarding_Warning_Label.Foreground = ""
		$Offboarding_Warning_Label.FontSize = ""
	
		$Offboarding_Warning_Block.Visibility = "Collapsed"					
	
		$Offboarding_Warning.IsExpanded = $false										
	
		$Offboarding_Block_OK.Visibility = "Visible"
		$Offboarding_Block_KO.Visibility = "Collapsed"
		
		
		$Offboarding_Basic.IsExpanded = $true
    }
Function Warning_Users_Block
	{
		$Warning_Label.Foreground = "#DC2626"
		$Warning_Label.FontSize = "16"
	
		$Global_Warning_Block.Visibility = "Visible"					
	
		$Expander_Warning.IsExpanded = $True										
	
		$User_Block_OK.Visibility = "Collapsed"
		$User_Block_KO.Visibility = "Visible"
		
		$Expander_Selection_Block.Visibility = "Visible"	
		
		$Expander_Basic.IsExpanded = $False
		$Expander_GroupMembership_Block.Visibility = "Collapsed"
		$Expander_GroupMembership.IsExpanded = $False
    }
    
Function Disable_Warning_Users_Block
	{
		$Warning_Label.Foreground = ""
		$Warning_Label.FontSize = ""
	
		$Global_Warning_Block.Visibility = "Collapsed"					
	
		$Expander_Warning.IsExpanded = $false										
	
		$User_Block_OK.Visibility = "Visible"
		$User_Block_KO.Visibility = "Collapsed"
		
		$Expander_Selection_Block.Visibility = "Visible"	
		
		$Expander_Basic.IsExpanded = $true
		$Expander_GroupMembership_Block.Visibility = "Collapsed"
		$Expander_GroupMembership.IsExpanded = $False
    }
    
Function Warning_Computers_Block
	{
		$Computer_Warning_Label.Foreground = "#DC2626"
		$Computer_Warning_Label.FontSize = "16"
	
		$Computer_Global_Warning_Block.Visibility = "Visible"					
	
		$Computer_Expander_Warning.IsExpanded = $True										
	
		$Computer_Block_OK.Visibility = "Collapsed"
		$Computer_Block_KO.Visibility = "Visible"
		
		$Computer_Expander_Selection_Block.Visibility = "Visible"	
		
		$Computer_Expander_Basic.IsExpanded = $False
		$Computer_Expander_GroupMembership_Block.Visibility = "Collapsed"
		$Computer_Expander_GroupMembership.IsExpanded = $False		
		
		$DatagGrid_MultiComputers.Visibility = "Collapsed"
	}

# ----------------------------------------------------------------------
# Part - Function for displaying infos when a user has been found
# ----------------------------------------------------------------------

Function User_Found_Custo
	{
		$User_Block_OK.Visibility = "Visible"
		$User_Block_KO.Visibility = "Collapsed"		
		
		$DatagGrid_MultiUsers.Visibility = "Collapsed"
			
		$Global_Warning_Block.Visibility = "Collapsed"					
	
		$Expander_Warning.IsExpanded = $False										
	
		$User_Block_OK.Visibility = "Visible"
		$User_Block_KO.Visibility = "Collapsed"
		
		$Expander_Selection_Block.Visibility = "Visible"
		$Expander_Basic_Block.Visibility = "Visible"
		$Expander_More_Block.Visibility = "Visible"
		$Expander_More_options_Block.Visibility = "Visible"									

		$Account_Value.Content = $Get_User_Infos.SamAccountName
		$DisplayName_Value.Content = $Get_User_Infos.Name
		$UserOU_Value.Text = $Get_User_Infos.DistinguishedName	
		$UserOU_Value.BorderBrush = "Transparent" # 
		$LastLogOn_Value.Content = $Get_User_Infos.LastLogonDate	
		$Locked_Value.Content = $Get_User_Infos.LockedOut		
		
		$Dept_Value.Content = $Get_User_Infos.Department	 
		$IsEnabled_Value.Content = $Get_User_Infos.Enabled			
		$LastBadPWD_Value.Content = $Get_User_Infos.LastBadPasswordAttempt									
		$Mail_Value.Content = $Get_User_Infos.Mail	
		$Office_Value.Content = $Get_User_Infos.Office	
		$IsPWDExpired_Value.Content = $Get_User_Infos.PasswordExpired									
		$PWDLastChange_Value.Content = $Get_User_Infos.PasswordLastSet		
		$PWDNeverExpires_Value.Content = $Get_User_Infos.PasswordNeverExpires									
		$WhenChanged_Value.Content = $Get_User_Infos.WhenChanged									
		$WhenCreated_Value.Content = $Get_User_Infos.WhenCreated	
		$CannotChangePassword_Value.Content = $Get_User_Infos.CannotChangePassword	

		
		$User = $Get_User_Infos.SamAccountName						
		$PWD_Expire_Date = Get-ITCorePasswordExpiry -Account $User		

		$PWD_Expiration_Date_Value.Content = $(if ($PWD_Expire_Date) { $PWD_Expire_Date } else { (T "Never") })

		$Get_User_Groups = Get-ITCoreGroupNames -Identity ([string]$Get_User_Infos.DistinguishedName)
		ForEach ($Group in $Get_User_Groups)				
			{
				$Groups_values = New-Object PSObject
				$Groups_values = $Groups_values | Add-Member Name $Group -passthru		
				$DatagGrid_Groups.Items.Add($Groups_values) > $null		
			}											

		$state = Get-ITCoreAccountState -Account $Get_User_Infos
		If ($state.Locked)
			{
				Warning_Users_Block								
				$Warning_Label.Content = (T "Account $MyUser is locked")
				$User_Unlock_Account.IsEnabled = $True	

				$Expander_More_options.IsExpanded = $True				
				$Expander_Basic.IsExpanded = $False
				$User_Unlock_Account.BorderBrush = "Red"	
				$User_Unlock_Account.BorderThickness = "2"
				$User_Unlock_Account.ToolTip = "Unlock the user account"				
			}
		Else
			{
				$User_Unlock_Account.IsEnabled = $true		
				$User_Unlock_Account.ToolTip = "This user account is not locked"								
			}									
		
		If ($state.Disabled) 
			{
				Warning_Users_Block									
				$Warning_Label.Content = (T "Account $MyUser is disabled")
				$Expander_More_options.IsExpanded = $True				
				$Expander_Basic.IsExpanded = $False			
				
			}
		Else
			{
			}											

		If ($state.PasswordExpired)  
			{
				Warning_Users_Block
				$Expander_More_options.IsExpanded = $True				
				$Expander_Basic.IsExpanded = $False
				$Change_Password.BorderBrush = "Red"	
				$Change_Password.BorderThickness = "2"	
				$Warning_Label.Content = (T "Password for $MyUser has expired")
			}
		Else
			{
                $Change_Password.BorderBrush = "Transparent"
			}	

			
		If ($state.Healthy)
			{
				$Expander_Basic.IsExpanded = $True
				$Expander_More.IsExpanded = $False				
			}	
    }

# ----------------------------------------------------------------------
# Part - Function for displaying infos when a Office user has been found
# ----------------------------------------------------------------------

Function Office_User_Found_Custo{

    $Office_Block_OK.Visibility = "Visible"
    $Office_Block_KO.Visibility = "Collapsed"

    $Office_DatagGrid_MultiUsers.Visibility = "Collapsed"  
    $Office_Warning_Block.Visibility = "Collapsed"					
    $Office_Warning.IsExpanded = $False										
    
    $Office_Expander_Selection_Block.Visibility = "Visible"
    $Office_Basic_Block.Visibility = "Visible"
    $Office_Basic.IsExpanded = $True

    $Office_IsEnabled_Value.Content = $Get_Office_User_Infos.BlockCredential #si
    $Office_365_Value.Content = $Get_Office_User_Infos.Office #si
    $Office_UPN_Value.Content = $Get_Office_User_Infos.UserPrincipalName

    $Office_Licenses = (Get-ITCoreM365Skus).AccountSkuId
    foreach($License in $Office_Licenses){
        $Licenses_List.Items.Add($License)
    }

    foreach ($License in $Get_Office_User_Infos.Licenses) {
        $License_values = New-Object PSObject
        $License_values = $License_values | Add-Member License $License.AccountSkuId -PassThru
        $Office_DatagGrid_License.Items.Add($License_values) > $null
        $Licenses_List.Items.Remove($License.AccountSkuId)             
    }
}

# ----------------------------------------------------------------------
# Part - Function for displaying infos when a Offboarding user has been found
# ----------------------------------------------------------------------

Function Offboarding_User_Found_Custo
{
    $Offboarding_Block_OK.Visibility = "Visible"
    $Offboarding_Block_KO.Visibility = "Collapsed"

    $Offboarding_DatagGrid_MultiUsers.Visibility = "Collapsed"  
    $Offboarding_Warning_Block.Visibility = "Collapsed"					
    $Offboarding_Warning.IsExpanded = $False										
    
    $Offboarding_Expander_Selection_Block.Visibility = "Visible"
    $Offboarding_Basic_Block.Visibility = "Visible"
    $Offboarding_More_options_Block.Visibility = "Visible"									

    $Offboarding_Account_Value.Content = $Get_Offboarding_User_Infos.SamAccountName #si
    $Offboarding_DisplayName_Value.Content = $Get_Offboarding_User_Infos.Name #si
    $Offboarding_UserOU_Value.Text = $Get_Offboarding_User_Infos.DistinguishedName #si
    $Offboarding_UserOU_Value.BorderBrush = "Transparent" 
    $Offboarding_LastLogOn_Value.Content = $Get_Offboarding_User_Infos.LastLogonDate #si
    $Offboarding_Locked_Value.Content = $Get_Offboarding_User_Infos.LockedOut		 #si
    	 
    $Offboarding_IsEnabled_Value.Content = $Get_Offboarding_User_Infos.Enabled			#si
  									
  
    $Offboarding_IsPWDExpired_Value.Content = $Get_Offboarding_User_Infos.PasswordExpired	#si								
    $Offboarding_PWDLastChange_Value.Content = $Get_Offboarding_User_Infos.PasswordLastSet		#si
									

    
    $User = $Get_Offboarding_User_Infos.SamAccountName

    $PWD_Expire_Date = Get-ITCorePasswordExpiry -Account $User		
    $Offboarding_PWD_Expiration_Date_Value.Content = $(if ($PWD_Expire_Date) { $PWD_Expire_Date } else { (T "Never") })								
    
    $state = Get-ITCoreAccountState -Account $Get_Offboarding_User_Infos
    $Preserve_Mailbox.IsChecked = $false
    If ($state.Disabled) 
        {
            Warning_Offboarding_Block		#change							
            $Offboarding_Warning_Label.Content = (T "Account $User is disabled")
            $Offboarding_More_options.IsExpanded = $True				
            $Offboarding_Basic.IsExpanded = $False
            $User_Enable_Account.IsEnabled = $true
            $User_Enable_Account.BorderBrush = "Red"	
            $User_Enable_Account.BorderThickness = "2"	
            $User_Enable_Account.ToolTip = "Enable the user account"
            $Remove_AD_User.IsEnabled = $False
            $Remove_AD_Computer.IsEnabled = $False
            $Lock_Redmine.IsEnabled = $False
            $Lock_Slack.IsEnabled = $False
            $Remove_From_Firewall.IsEnabled = $False
            $Remove_Office.IsEnabled = $False
            $Check_All.IsEnabled = $False

            
        }
    Else
        {
            $User_Enable_Account.IsEnabled = $true
            $User_Enable_Account.BorderBrush = "Transparent"	
            $User_Enable_Account.ToolTip = "Disable this user account"
            $Remove_AD_User.IsEnabled = $True
            $Remove_AD_Computer.IsEnabled = $True
            $Lock_Redmine.IsEnabled = [bool](Test-ITCoreIntegration 'redmine')
            $Lock_Slack.IsEnabled = [bool](Test-ITCoreIntegration 'slack')
            $Remove_From_Firewall.IsEnabled = [bool](Test-ITCoreIntegration 'firewalls')
            $Remove_Office.IsEnabled = [bool](Test-ITCoreIntegration 'office365')
            $Check_All.IsEnabled = $True							
        }

        
    If ($state.Healthy)
        {
            $Offboarding_Basic.IsExpanded = $True				
        }	
}
function Onboarding_Success_Custo{

    $Onboarding_Block_KO.Visibility = "Collapsed"
    $Onboarding_Block_OK.Visibility = "Visible"

    
}

# ----------------------------------------------------------------------
# Part - Function for displaying infos when a computer has been found
# ----------------------------------------------------------------------	

Function Computer_Found_Custo
	{
		$Computer_Expander_Basic.IsExpanded = $True
		$Computer_Expander_More.IsExpanded = $False		

		$Computer_Block_OK.Visibility = "Visible"
		$Computer_Block_KO.Visibility = "Collapsed"		
		
		$Computer_Global_Warning_Block.Visibility = "Collapsed"						
		$Computer_Expander_Warning.IsExpanded = $False										
	
		$Computer_Expander_Selection_Block.Visibility = "Visible"
		$Computer_Expander_Basic_Block.Visibility = "Visible"
		$Computer_Expander_More_Block.Visibility = "Visible"
		$Computer_Expander_More_options_Block.Visibility = "Visible"									

		$Computer_DisplayName_Value.Content = $Get_Computer_Infos.Name
		$Computer_LastLogOn_Value.Content = $Get_Computer_Infos.LastLogonDate	
		
		$ComputerOU_Value.Text = $Get_Computer_Infos.DistinguishedName	
		$ComputerOU_Value.BorderBrush = "Transparent"	

		$SID_Value.Content = $Get_Computer_Infos.SID	
		$OSVersion_Value.Content = $Get_Computer_Infos.OperatingSystemVersion	
		$OS_Value.Content = $Get_Computer_Infos.OperatingSystem	
		$OSServicePack_Value.Content = $Get_Computer_Infos.OperatingSystemServicePack	
		$IP_Value.Content = $Get_Computer_Infos.IPv4Address	
		$DNSName_Value.Content = $Get_Computer_Infos.DNSHostName
		
		$Computer_IsEnabled_Value.Content = $Get_Computer_Infos.Enabled			
		$Computer_Locked_Value.Content = $Get_Computer_Infos.LockedOut					
		
		$Computer_IsPWDExpired_Value.Content = $Get_Computer_Infos.PasswordExpired									
		$Computer_PWDLastChange_Value.Content = $Get_Computer_Infos.PasswordLastSet	

		$Location_Value.Content = $Get_Computer_Infos.Location			
		$Description_Value.Content = $Get_Computer_Infos.Description			
		$Computer_WhenChanged_Value.Content = $Get_Computer_Infos.WhenChanged									
		$Computer_WhenCreated_Value.Content = $Get_Computer_Infos.WhenCreated	

		$ObjCat_Value.Text = $Get_Computer_Infos.ObjectCategory	
		$ObjCat_Value.BorderBrush = "Transparent"									

		$CanonicalName_Value.Text = $Get_Computer_Infos.CanonicalName
		$CanonicalName_Value.BorderBrush = "Transparent"

		$PrimaryGroup_Value.Text = $Get_Computer_Infos.PrimaryGroup	
		$PrimaryGroup_Value.BorderBrush = "Transparent"	
								
		$Get_Computer_Group = Get-ITCoreGroupNames -Identity ([string]$Get_Computer_Infos.DistinguishedName)
		ForEach ($Group in $Get_Computer_Group)				
			{
				$Groups_values = New-Object PSObject
				$Groups_values = $Groups_values | Add-Member Name $Group -passthru		
				$Computer_DatagGrid_Groups.Items.Add($Groups_values) > $null		
			}											

		$state = Get-ITCoreAccountState -Account $Get_Computer_Infos
		If ($state.Disabled) 
			{
				Warning_Computers_Block									
				$Computer_Warning_Label.Content = (T "$MyComputer is disabled")
				$Computer_Expander_More_options.IsExpanded = $True				
				$Computer_Expander_Basic.IsExpanded = $False
				$Computer_Enable_Account.IsEnabled = $true
				$Computer_Enable_Account.BorderBrush = "Red"	
				$Computer_Enable_Account.BorderThickness = "2"	
				$Computer_Enable_Account.ToolTip = "Enable this computer"				
				
			}
		Else
			{
                $Computer_Enable_Account.IsEnabled = $true
                $Computer_Enable_Account.BorderBrush = "Transparent"	
				$Computer_Enable_Account.ToolTip = "Disable the computer"								
			}		

			
			
		If ($state.Locked)
			{
				Warning_Computers_Block								
				$Computer_Warning_Label.Content = (T "$MyComputer is locked")
				$Computer_Unlock_Account.IsEnabled = $True	

				$Computer_Expander_More_options.IsExpanded = $True				
				$Computer_Expander_Basic.IsExpanded = $False
				$Computer_Unlock_Account.BorderBrush = "Red"	
				$Computer_Unlock_Account.BorderThickness = "2"
				$Computer_Unlock_Account.ToolTip = "Unlock this computer"				
			}
		Else
			{
				$Computer_Unlock_Account.IsEnabled = $False		
				$Computer_Unlock_Account.ToolTip = "This computer is not locked"								
			}		


		If ($state.PasswordExpired)  
			{
				Warning_Computers_Block
				$Computer_Expander_More_options.IsExpanded = $True				
				$Computer_Expander_Basic.IsExpanded = $False
				$Computer_Warning_Label.Content = (T "Password for $MyComputer has expired")
			}
		Else
			{
			}

		
       $Ping_Status.Content = "..."
        $Ping_Status.Foreground = "#6B7280"
        $Comp_Name = [string]$Get_Computer_Infos.Name
        # one ping in the background: an offline computer no longer freezes the window
        if (-not (Test-ITCoreBackgroundBusy -Key "ping-$Comp_Name")) { Start-ITCoreBackground -Key "ping-$Comp_Name" -SkipActiveDirectory -ArgumentList $Comp_Name -Script {
            param($n)
            [pscustomobject]@{ Name = $n; Online = (Test-ITCoreComputerOnline -Name $n) }
        } -OnSuccess {
            param($result)
            if ([string]$Global:Get_Computer_Infos.Name -ne [string]$result.Name) { return }
            if ($result.Online) { $Ping_Status.Content = "True"; $Ping_Status.Foreground = "#16A34A" }
            else { $Ping_Status.Content = "False"; $Ping_Status.Foreground = "#DC2626" }
        } -OnError {
            param($message)
            $Ping_Status.Content = "False"
            $Ping_Status.Foreground = "#DC2626"
        } }
    }
    
# ----------------------------------------------------------------------
# Part - Function to clear user informations
# ----------------------------------------------------------------------

Function Clear_Users_Datas
	{
		$User_TxtBox.Text = ""
		
		$User_Block_OK.Visibility = "Collapsed"
		$User_Block_KO.Visibility = "Collapsed"			
		$Global_Warning_Block.Visibility = "Collapsed"						
	
		$User_Block_OK.Visibility = "Collapsed"
		$User_Block_KO.Visibility = "Collapsed"
		$Expander_GroupMembership_Block.Visibility = "Collapsed"
		
		$Expander_Selection_Block.Visibility = "Visible"
		$Expander_Basic_Block.Visibility = "Visible"
		$Expander_More_Block.Visibility = "Visible"
		$Expander_More_options_Block.Visibility = "Visible"		

		$Expander_Change_Password_Block.Visibility = "Collapsed"		

		$Account_Value.Content = ""
		$DisplayName_Value.Content = ""
		$UserOU_Value.Text = ""
		$UserOU_Value.BorderBrush = "Transparent"
		$LastLogOn_Value.Content = ""	
		$Locked_Value.Content = ""		
		
		$Dept_Value.Content = ""	 
		$IsEnabled_Value.Content = ""		
		$LastBadPWD_Value.Content = ""								
		$Mail_Value.Content = ""	
		$Office_Value.Content = ""	
		$IsPWDExpired_Value.Content = ""									
		$PWDLastChange_Value.Content = ""	
		$PWDNeverExpires_Value.Content = ""								
		$WhenChanged_Value.Content = ""									
		$WhenCreated_Value.Content = ""
		$CannotChangePassword_Value.Content = ""
											
		$PWD_Expiration_Date_Value.Content = ""
		
		$Get_User_Groups = $null
		$Warning_Label.Content = ""	

		$Expander_More_options.IsExpanded = $False				
		$Expander_Basic.IsExpanded = $False
		$Expander_More.IsExpanded = $False	

    }

# ----------------------------------------------------------------------
# Part - Function to clear Office informations
# ----------------------------------------------------------------------

Function Clear_Office_Datas {
    $Office_TxtBox.Text = ""

    $Office_Block_OK.Visibility = "Collapsed"
    $Office_Block_KO.Visibility = "Collapsed"			
    $Office_Warning_Block.Visibility = "Collapsed"

    $Office_Expander_Selection_Block.Visibility = "Visible"
    $Office_Basic_Block.Visibility = "Visible"	
        
    $Office_IsEnabled_Value.Content = ""		
    $Office_365_Value.Content = ""
    $Office_UPN_Value.Content = ""
    $Available_Licenses.Content = "0"
    $Licenses_List.items.clear()
        
    $Office_Warning_Label.Content = ""	
    $Office_Basic.IsExpanded = $False
    $Licenses_List.IsEnabled = $True
    $Add_Licenses_btn.Visibility = "Visible"
    $Remove_Licenses_btn.Visibility = "Collapsed"
}

# ----------------------------------------------------------------------
# Part - Function to clear Offboarding informations
# ----------------------------------------------------------------------
Function Clear_Offboarding_Datas
    {
        $Offboarding_TxtBox.Text = ""
        
        $Offboarding_Block_OK.Visibility = "Collapsed"
        $Offboarding_Block_KO.Visibility = "Collapsed"			
        $Offboarding_Warning_Block.Visibility = "Collapsed"						
        
        $Offboarding_Expander_Selection_Block.Visibility = "Visible"
        $Offboarding_Basic_Block.Visibility = "Visible"			

        $Offboarding_Account_Value.Content = "" #si
        $Offboarding_DisplayName_Value.Content = "" #si
        $Offboarding_UserOU_Value.Text = "" #si
        $Offboarding_UserOU_Value.BorderBrush = "Transparent" #si
        $Offboarding_LastLogOn_Value.Content = "" #si	
        $Offboarding_Locked_Value.Content = ""	#si	
        
        $Offboarding_IsEnabled_Value.Content = "" #si		
        $Offboarding_IsPWDExpired_Value.Content = ""	#si								
        $Offboarding_PWDLastChange_Value.Content = ""	#si
        $Offboarding_PWD_Expiration_Date_Value.Content = "" #si
        
        $Offboarding_Warning_Label.Content = ""	
        $Offboarding_Basic.IsExpanded = $False
    }

# ----------------------------------------------------------------------
# Part - Function to clear computer informations
# ----------------------------------------------------------------------

Function Clear_Computer_Datas
	{
		$Computer_TxtBox.Text = ""
		
		$Computer_Block_OK.Visibility = "Collapsed"
		$Computer_Block_KO.Visibility = "Collapsed"			
		$Computer_Global_Warning_Block.Visibility = "Collapsed"						
		$Computer_Expander_Warning.IsExpanded = $False		

		$Computer_Expander_Selection.IsExpanded = $True	
	
		$Computer_Block_OK.Visibility = "Collapsed"
		$Computer_Block_KO.Visibility = "Collapsed"
		
		$Computer_Enable_Account.BorderBrush = "Transparent"
		$Computer_Enable_Account.BorderThickness = "0"			
		
		$Computer_Expander_Selection_Block.Visibility = "Visible"
		$Computer_Expander_Basic_Block.Visibility = "Visible"
		$Computer_Expander_More_Block.Visibility = "Visible"
		$Computer_Expander_More_options_Block.Visibility = "Visible"									

		$Computer_IsEnabled_Value.Content = ""
		$Computer_Locked_Value.Content = ""
		$Computer_IsPWDExpired_Value.Content = ""
		$Computer_DisplayName_Value.Content = ""
		$Computer_PWDLastChange_Value.Content = ""
		$Computer_LastLogOn_Value.Content = ""
		$Computer_LastLogOn_Value.Content = ""
		
		$Ping_Status.Content = ""
		
		$ComputerOU_Value.Text = ""
		$ComputerOU_Value.BorderBrush = "Transparent"
		
		$SID_Value.Content = ""
		$DNSName_Value.Content = ""
		
		$CanonicalName_Value.Text = ""
		$CanonicalName_Value.BorderBrush = "Transparent"		
		
		$PrimaryGroup_Value.Text = ""		

		$Location_Value.Content = ""
		
		$ObjCat_Value.Text = ""
		$ObjCat_Value.BorderBrush = "Transparent"	
		
		$Description_Value.Content = ""
		$OSVersion_Value.Content = ""
		$OS_Value.Content = ""
		$OSServicePack_Value.Content = ""
		$IP_Value.Content = ""
		$Computer_WhenCreated_Value.Content = ""
		$Computer_WhenChanged_Value.Content = ""
													
		$Get_Computer_Groups = $null
        
        if($Computer_DatagGrid_Groups.Item -ne $null)
            {
                $Computer_DatagGrid_Groups.Item.Clear()
            }
		$Computer_Warning_Label.Content = ""	

		$Computer_Expander_More.IsExpanded = $False				
		$Computer_Expander_Basic.IsExpanded = $False

    }

Function Clear_Onboarding_Datas
    {
        $Onboarding_Block_OK.Visibility = "Collapsed"
        $Onboarding_Block_KO.Visibility = "Collapsed"
        $Onboarding_TxtBox.Text = ""
        if (Get-Command Clear-OnboardingOptions -ErrorAction SilentlyContinue) { Clear-OnboardingOptions }

        $User_Info_Street.Text = ""
        $User_Info_Street.BorderBrush = "Gray"

        $User_Info_City.Text = ""
        $User_Info_City.BorderBrush = "Gray"

        $User_Info_State.Text = ""
        $User_Info_State.BorderBrush = "Gray"
        
        $User_Info_Zip.Text = ""
        $User_Info_Zip.BorderBrush = "Gray"

        $User_Info_Country.SelectedIndex = -1
        $User_Info_Country.BorderBrush = "Gray"

        $User_Info_Notes.Text = "Emergency contact:"
        $User_Info_Notes.BorderBrush = "Gray"

        $User_Info_Mobile.Text = ""
        $User_Info_Mobile.BorderBrush = "Gray"
        $User_Info_Password.IsEnabled = $False

        $User_Org_Company.Items.Clear()
        $User_Org_Company.IsEnabled = $False
        $User_Org_Company.BorderBrush = "Gray"

        $User_Org_Department.SelectedIndex = -1
        $User_Org_Department.BorderBrush = "Gray"

        $User_Org_Office.Items.Clear()
        $User_Org_Office.IsEnabled = $False
        $User_Org_Office.BorderBrush = "Gray"

        $User_Org_Manager.Items.Clear()
        $User_Org_Manager.IsEnabled = $False
        $User_Org_Manager.BorderBrush = "Gray"

        $User_Org_Group.Items.Clear()
        $User_Org_Group.IsEnabled = $False
        $User_Org_Group.BorderBrush = "Gray"

        $User_Org_Title.Items.Clear()
        $User_Org_Title.IsEnabled = $False
        $User_Org_Title.BorderBrush = "Gray"
    }

########################################################################################################################################################################################################	
#*******************************************************************************************************************************************************************************************************
#																						 MAIN CONTROLS ACTIONS
#*******************************************************************************************************************************************************************************************************
########################################################################################################################################################################################################

############################################################################################################
# 								ACTION ON CLICK ON THE CLOSE BUTTON
############################################################################################################

# ---------------------------------------------------------------------
# Action on close user GUI
# ---------------------------------------------------------------------

# Action on the close button
# Window size, position and last tab are remembered between runs (src\Core\UiState.ps1)
function Save-WindowState
{
    try
        {
            $b = if ($Main_Window.WindowState -eq 'Maximized') { $Main_Window.RestoreBounds } else { New-Object System.Windows.Rect($Main_Window.Left, $Main_Window.Top, $Main_Window.ActualWidth, $Main_Window.ActualHeight) }
            if ($b.Width -le 0 -or $b.Height -le 0) { return }
            $state = if ($Main_Window.WindowState -eq 'Maximized') { 'Maximized' } else { 'Normal' }
            Save-ITCoreUiState -Left $b.Left -Top $b.Top -Width $b.Width -Height $b.Height -WindowState $state -Tab ([string]$MainTabs.SelectedItem.Name)
        }
    catch { }
}
function Restore-WindowState
{
    $s = Read-ITCoreUiState
    if ($null -eq $s) { return }
    try
        {
            $r = Resolve-ITCoreWindowBounds -State $s -ScreenLeft ([System.Windows.SystemParameters]::VirtualScreenLeft) -ScreenTop ([System.Windows.SystemParameters]::VirtualScreenTop) `
                -ScreenWidth ([System.Windows.SystemParameters]::VirtualScreenWidth) -ScreenHeight ([System.Windows.SystemParameters]::VirtualScreenHeight) `
                -MinWidth $Main_Window.MinWidth -MinHeight $Main_Window.MinHeight
            $Main_Window.WindowStartupLocation = "Manual"
            $Main_Window.Left = $r.Left; $Main_Window.Top = $r.Top; $Main_Window.Width = $r.Width; $Main_Window.Height = $r.Height
            if ($s.WindowState -eq 'Maximized') { $Main_Window.WindowState = 'Maximized' }
            $tab = @($MainTabs.Items | Where-Object { $_.Name -eq $s.Tab -and $_.Visibility -eq 'Visible' }) | Select-Object -First 1
            if ($tab) { $MainTabs.SelectedItem = $tab }
        }
    catch { }
}
$Main_Window.Add_Closing({
if ($Global:ITCoreDemo) { return }
$_.Cancel = $true
Save-WindowState
$Main_Window.Hide()
})

# ---------------------------------------------------------------------
# Action on close Admin part GUI
# ---------------------------------------------------------------------

$Login_Window.Add_Closing({
	$_.Cancel = $true
	$Login_Window.Hide()					
})


################################################################################################################################"
# ACTIONS ON THE DIFFERENT WINDOW FROM CONTEXT MENU
################################################################################################################################"

$User_TxtBox.Add_MouseDoubleClick({
$User_TxtBox.Text = ""
})

############################################################################################################
# 											CHANGE PASSWORD PART
############################################################################################################

# ---------------------------------------------------------------------
# Action after clicking on change user password
# ---------------------------------------------------------------------

$Change_Password.Add_Click({	
If ($Expander_GroupMembership.IsExpanded -eq $False)	
    {
        $Expander_Change_Password.Background = "#3373F2"
    }
Else
    {
        $Expander_Change_Password.Background = "Gray"		
    }

If (($Expander_Change_Password.IsExpanded) -eq $True)
    {
        $Expander_Change_Password_Block.Visibility = "Collapsed"
        $Expander_Change_Password.IsExpanded = $False		
    }
Else
    {
        $Expander_Change_Password_Block.Visibility = "Visible"
        $Expander_Change_Password.IsExpanded = $True		
    }
})

# ---------------------------------------------------------------------
# Action after clicking on set the user password
# ---------------------------------------------------------------------

$Set_Password.Add_Click({		
$User = $Get_User_Infos.SamAccountName
$First_PWD = $First_Password.Password.ToString()
$Second_PWD = $Confirm_Password.Password.ToString()

If (($First_Password.Password) -eq "")
    {
        $First_Password.Borderbrush = "Red"
    }
    
If (($Confirm_Password.Password) -eq "")
    {
        $Confirm_Password.Borderbrush = "Red"
    }

Initialize-ITCoreAdminCredential		

If ((($First_Password.Password) -ne "") -and (($Confirm_Password.Password) -ne ""))
    {
        If (($First_Password.Password) -eq ($Confirm_Password.Password))
            {
                $First_Password.Borderbrush = "Blue"
                $Confirm_Password.Borderbrush = "Blue"	

                $okAndCancel = [ITCore.UI.DialogStyle]::AffirmativeAndNegative
                $result = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window,"Change password","Do you really want to change the user password?",$okAndCancel)
                If($result -eq "Affirmative")
                    {
                        Try	
                            {
                                Set-ITCorePassword -User $User -NewPassword (ConvertTo-SecureString -String $First_PWD -AsPlainText -Force)
                                    
                                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Success :-)", "Password has been successfully updated")
                                User_Found_Custo									
                            }
                        Catch
                            {							
                                $message = if ($Global:ITCoreRole -eq 'delegated') { $_.Exception.Message } else { "Can not change the password.`n`nCheck your rights or go to the admin part." }
                                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", $message)
                            }									
                    }					
            }
        Else
            {
                $First_Password.Borderbrush = "Red"
                $Confirm_Password.Borderbrush = "Red"				
            }
    }
$Main_Window.Activate()
$Main_Window.Show()			
})

############################################################################################################
# 											DISPLAY GROUPS PART
############################################################################################################

# ---------------------------------------------------------------------
# Action after clicking on display users group
# ---------------------------------------------------------------------

$User_Display_Groups.Add_Click({	
If ($Expander_Change_Password.IsExpanded -eq $False)	
    {
        $Expander_GroupMembership.Background = "#3373F2"
    }
Else
    {
        $Expander_GroupMembership.Background = "Gray"		
    }

If (($Expander_GroupMembership.IsExpanded) -eq $True)
    {
        $Expander_GroupMembership_Block.Visibility = "Collapsed"
        $Expander_GroupMembership.IsExpanded = $False		
    }
Else
    {
        $Expander_GroupMembership_Block.Visibility = "Visible"
        $Expander_GroupMembership.IsExpanded = $True		
    }
})

# ---------------------------------------------------------------------
# Action after clicking on display computer group
# ---------------------------------------------------------------------

$Computer_Display_Groups.Add_Click({			

    If (($Computer_Expander_GroupMembership.IsExpanded) -eq $True)
        {
            $Computer_Expander_GroupMembership_Block.Visibility = "Collapsed"
            $Computer_Expander_GroupMembership.IsExpanded = $False		
        }
    Else
        {
            $Computer_Expander_GroupMembership_Block.Visibility = "Visible"
            $Computer_Expander_GroupMembership.IsExpanded = $True		
        }
})

############################################################################################################
# 											ENABLE / DISABLE ACCOUNT PART
############################################################################################################

# ---------------------------------------------------------------------
# Action after clicking on enable computer account
# ---------------------------------------------------------------------

$Computer_Enable_Account.Add_Click({
$computer = $Get_Computer_Infos.Name
$Account_Status = $Get_Computer_Infos.Enabled

Initialize-ITCoreAdminCredential			

If (($Get_Computer_Infos.Enabled) -eq "True")	
    {
        $okAndCancel = [ITCore.UI.DialogStyle]::AffirmativeAndNegative
        $result = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Computers_Window,"Disable account","Do you want to disable the computer $computer ?",$okAndCancel)
        If($result -eq "Affirmative")
            {
                Try	
                    {
                        Disable-ITCoreComputer -Name $computer
                        [ITCore.UI.Dialogs]::ShowMessageAsync($Computers_Window, "Success :-)", "Computer $computer has been successfully disabled and moved to Disabled Domain Computers OU")																											
                    }
                Catch
                    {
                        [ITCore.UI.Dialogs]::ShowMessageAsync($Computers_Window, "Oops :-(", "Can not disable the account.`n`nCheck your rights or go to the admin part.")																			
                    }
            }
        Else
            {
            }					
    }
Else
    {
        $okAndCancel = [ITCore.UI.DialogStyle]::AffirmativeAndNegative
        $result = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Computers_Window,"Enable account","Do you want to enable the computer $computer ?",$okAndCancel)
        If($result -eq "Affirmative")
            {
                Try	
                    {
                        Enable-ITCoreComputer -Name $computer
                        [ITCore.UI.Dialogs]::ShowMessageAsync($Computers_Window, "Success :-)", "Computer $computer has been successfully enabled and moved to Domain Computers OU")																			
                    }
                Catch
                    {
                        [ITCore.UI.Dialogs]::ShowMessageAsync($Computers_Window, "Oops :-(", "Can not enable the account.`n`nCheck your rights or go to the admin part.")																									
                    }
            }
        Else
            {
            }
    }
$Computers_Window.Activate()
$Computers_Window.Show()			
})

############################################################################################################
# 											DELETE ACCOUNT PART
############################################################################################################

# ---------------------------------------------------------------------
# Action after clicking on delete user account
# ---------------------------------------------------------------------

$Delete_User_Account.Add_Click({
$User = $Get_User_Infos.SamAccountName

Initialize-ITCoreAdminCredential				

$okAndCancel = [ITCore.UI.DialogStyle]::AffirmativeAndNegative
$result = [ITCore.UI.Dialogs]::ShowTypedConfirmation($Main_Window, "Delete account", "Do you want to delete the account $User ?", [string]$User, "Type the account name to confirm:")
If($result -eq "Affirmative")
    {
        Try	
            {
                Remove-ITCoreUser -User $User
                    
                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Success :-)", "Account $User has been successfully deleted")	
                User_Found_Custo					
            }
        Catch
            {							
                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Can not delete the account.`n`nCheck your rights or go to the admin part.")													
            }							
    }
Else
    {
    }		
$Users_Window.Activate()
$Users_Window.Show()			
})

# ---------------------------------------------------------------------
# Action after clicking on delete computer account
# ---------------------------------------------------------------------

$Delete_Computer_Account.Add_Click({
$Computer = $Get_Computer_Infos.Name

Initialize-ITCoreAdminCredential		

$okAndCancel = [ITCore.UI.DialogStyle]::AffirmativeAndNegative
$result = [ITCore.UI.Dialogs]::ShowTypedConfirmation($Main_Window, "Delete account", "Do you want to delete the account $Computer ?", [string]$Computer, "Type the account name to confirm:")
If($result -eq "Affirmative")
    {
        Try	
            {
                Remove-ITCoreComputer -Name $Computer
                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Success :-)", "Account $Computer has been successfully deleted")									
            }
        Catch
            {							
                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Can not delete the account.`n`nCheck your rights or go to the admin part.")													
            }						
    }
Else
    {
    }		
$Computers_Window.Activate()
$Computers_Window.Show()			
})

############################################################################################################
# 											UNLOCK ACCOUNT PART
############################################################################################################

# ---------------------------------------------------------------------
# Action after clicking on unlock user account
# ---------------------------------------------------------------------

$User_Unlock_Account.Add_Click({
$User = $Get_User_Infos.SamAccountName
$Main_Window.Activate()
$Main_Window.Show()	

Initialize-ITCoreAdminCredential			

if ($User -ne $null)
    {		
        $okAndCancel = [ITCore.UI.DialogStyle]::AffirmativeAndNegative
        $result = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window,"Unlock account","Do you want to unlock the account $User ?",$okAndCancel)
        If($result -eq "Affirmative")
            {
                Try	
                    {
                        Unlock-ITCoreAccount -Identity $User -UserAccount
                            
                        [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Success :-)", "User $User has been successfully unlocked")																		
                    }
                Catch
                    {
                        $message = if ($Global:ITCoreRole -eq 'delegated') { $_.Exception.Message } else { "Can not unlock the account $User.`n`nCheck your rights or go to the admin part." }
                        [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", $message)
                    }	
            }
        Else
            {
            }
    }
else 
    {
        [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Please select a user.")
    }		
$Main_Window.Activate()
$Main_Window.Show()		
})

# ---------------------------------------------------------------------
# Action after clicking on unlock computer account
# ---------------------------------------------------------------------

$Computer_Unlock_Account.Add_Click({
$computer = $Get_Computer_Infos.Name
$Main_Window.Activate()
$Main_Window.Show()

Initialize-ITCoreAdminCredential			
			
if($computer -ne $null)
    {
        $okAndCancel = [ITCore.UI.DialogStyle]::AffirmativeAndNegative
        $result = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window,"Unlock account","Do you want to unlock the account $computer ?",$okAndCancel)
        If($result -eq "Affirmative")
            {
                Try	
                    {			
                        Unlock-ITCoreAccount -Identity $computer
                                                                                                            
                        [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Success :-)", "Computer $computer has been successfully unlocked")																		
                    }
                Catch
                    {
                        [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Can not unlock the account $computer.`n`nCheck your rights or go to the admin part.")													
                    }	
            }
        Else
            {
            }
    }
else
    {
        [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Please select a user.")	
    }		
$Main_Window.Activate()
$Main_Window.Show()		
})

############################################################################################################
# 								CHECK USER / COMPUTER PROPERTIES PART
############################################################################################################

# ---------------------------------------------------------------------
# Action after clicking on check user properties
# ---------------------------------------------------------------------

$Check_User_btn.Add_Click({
$Global:MyUser = $User_TxtBox.Text.ToString()
$DatagGrid_Users.items.Clear()
$DatagGrid_Groups.items.Clear()
$lookup = Find-ITCoreUser -Text $MyUser
$MyUser = $lookup.Pattern
switch ($lookup.Status)
    {
        'Empty'
            {
                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Please select a user.")
                return
            }
        'Found'
            {
                $Global:Get_User_Infos = $lookup.Users[0]
                User_Found_Custo
            }
        'Multiple'
            {
                $Global:Get_User_Infos = $lookup.Users
                Warning_Users_Block
                $Warning_Label.Content = (T "Several entries have been found for $MyUser")
                $DatagGrid_MultiUsers.Visibility = "Visible"
                ForEach ($User in $lookup.Users)
                    {
                        $Users_values = New-Object PSObject
                        $Users_values = $Users_values | Add-Member Account $User.SamAccountName -passthru
                        $Users_values = $Users_values | Add-Member Name $User.Name -passthru
                        $DatagGrid_Users.Items.Add($Users_values) > $null
                    }
            }
        'NotFound'
            {
                $Global:Get_User_Infos = $null
                Clear_Users_Datas
                Warning_Users_Block
                $Warning_Label.Content = (T "Can not find the user $MyUser")
                $DatagGrid_MultiUsers.Visibility = "Collapsed"
            }
        default
            {
                Write-ITCoreLog -Level WARN -Message "User lookup failed : $($lookup.Message)"
                Warning_Users_Block
                $Warning_Label.Content = (T "Error with the command")
            }
    }
$Main_Window.Activate()
$Main_Window.Show()
})

# ---------------------------------------------------------------------
# Action after clicking on check Offboarding properties
# ---------------------------------------------------------------------

$Check_Offboarding_btn.Add_Click({
$Global:MyOffboardingUser = $Offboarding_TxtBox.Text.ToString()
$Offboarding_DatagGrid_Users.items.Clear()
$lookup = Find-ITCoreUser -Text $MyOffboardingUser
$MyOffboardingUser = $lookup.Pattern
switch ($lookup.Status)
    {
        'Empty'
            {
                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Please select a user.")
                return
            }
        'Found'
            {
                $Global:Get_Offboarding_User_Infos = $lookup.Users[0]
                Offboarding_User_Found_Custo
            }
        'Multiple'
            {
                $Global:Get_Offboarding_User_Infos = $lookup.Users
                Warning_Offboarding_Block
                $Offboarding_Warning_Label.Content = (T "Several entries have been found for $MyOffboardingUser")
                $Offboarding_DatagGrid_MultiUsers.Visibility = "Visible"
                ForEach ($User in $lookup.Users)
                    {
                        $Users_values = New-Object PSObject
                        $Users_values = $Users_values | Add-Member Account $User.SamAccountName -passthru
                        $Users_values = $Users_values | Add-Member Name $User.Name -passthru
                        $Offboarding_DatagGrid_Users.Items.Add($Users_values) > $null
                    }
            }
        'NotFound'
            {
                $Global:Get_Offboarding_User_Infos = $null
                Clear_Offboarding_Datas
                Warning_Offboarding_Block
                $Offboarding_Warning_Label.Content = (T "Can not find the user $MyOffboardingUser")
                $Offboarding_DatagGrid_MultiUsers.Visibility = "Collapsed"
            }
        default
            {
                Write-ITCoreLog -Level WARN -Message "Offboarding lookup failed : $($lookup.Message)"
                Warning_Offboarding_Block
                $Offboarding_Warning_Label.Content = (T "Error with the command")
            }
    }
$Main_Window.Activate()
$Main_Window.Show()
})

# ---------------------------------------------------------------------
# Action after clicking on check Office 365 License
# ---------------------------------------------------------------------

$Check_Office_btn.Add_Click({
    $Global:MyOfficeUser = $Office_TxtBox.Text.ToString()
    $Office_DatagGrid_Users.items.Clear()
    $Office_DatagGrid_License.items.Clear()
    Clear_Office_Datas
    If ($MyOfficeUser -ne "")
        {
            Try
                {
                    Connect-ITCoreGraph
                    $Global:Get_Office_User_Infos = Find-ITCoreM365User -Search $MyOfficeUser
                    
                    If ($Get_Office_User_Infos -ne $null)
                        {
                            If ($Get_Office_User_Infos.length -gt 1)
                                {
                                    Warning_Office_Block
                                    $Office_Warning_Label.Content = (T "Several entries have been found for $MyOfficeUser")
                                    $Office_DatagGrid_Users.Visibility = "Visible"
                                    ForEach ($User in $Get_Office_User_Infos)				
                                        {
                                            $Users_values = New-Object PSObject
                                            $Users_values = $Users_values | Add-Member License $User.isLicensed -passthru		
                                            $Users_values = $Users_values | Add-Member UPN $User.UserPrincipalName -passthru						
                                            $Office_DatagGrid_Users.Items.Add($Users_values) > $null		
                                        }
                                        
                                    # Close_modal_progress	
                                    $Main_Window.Activate()
                                    $Main_Window.Show()									
                                }
                            Else
                                {
                                    $Global:Get_Office_User_Infos = Get-ITCoreM365User -Upn $Get_Office_User_Infos.UserPrincipalName							
                                    Office_User_Found_Custo							
                                    # Close_modal_progress	
                                    $Main_Window.Activate()
                                    $Main_Window.Show()
                                }
                                    
                        }
                    Else
                        {
                            Clear_Office_Datas												
                            Warning_Office_Block		
                            $Office_Warning_Label.Content = (T "Can not find the user $MyOfficeUser")
                            $Office_DatagGrid_Users.Visibility = "Collapsed"
                            
                            # Close_modal_progress		
                            $Main_Window.Activate()
                            $Main_Window.Show()							
                        }		
                }
            Catch
                {	
                    Warning_Office_Block			
                    $Office_Warning_Label.Content = (T "Error with the command")
                    # Close_modal_progress			
                    $Main_Window.Activate()
                    $Main_Window.Show()					
                }				
        }
    Else
        {
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", "Please select a user.")				
        }
})

# ---------------------------------------------------------------------
# Aditional buttons for License management
# ---------------------------------------------------------------------

$Check_Licenses_btn.Add_Click({
    if ($Licenses_List.SelectedIndex -ne -1) {
        $License = $Licenses_List.SelectedItem
        $License_Count = Get-ITCoreM365Skus | Where-Object { $_.AccountSkuId -eq $License }
        $Available_Licenses.Content = $License_Count.ActiveUnits - $License_Count.ConsumedUnits  
    }
    else {
        [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", "Please select a license.")
    }
})

# ---------------------------------------------------------------------
# Action after clicking on Remove Licence button
# ---------------------------------------------------------------------
$Remove_Licenses_btn.Add_Click({
    $UPN = $Get_Office_User_Infos.UserPrincipalName
    $License = $Licenses_List.SelectedItem

    $okAndCancel = [ITCore.UI.DialogStyle]::AffirmativeAndNegative
    $result = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window,"Remove License","Do you want to remove the License $License ?",$okAndCancel)
    
    If ($result -eq "Affirmative")
        {
            Try
                {
                    Remove-ITCoreM365License -Upn $UPN -License $License
                    $Global:Get_Office_User_Infos = Get-ITCoreM365User -Upn $UPN

                    $Office_DatagGrid_License.Items.Clear()
                    $Licenses_List.Items.Clear()

                    $Add_Licenses_btn.Visibility = "Visible"
                    $Remove_Licenses_btn.Visibility = "Collapsed"
                    $Licenses_List.IsEnabled = $True

                    Office_User_Found_Custo

                    [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Success", "The License $License has been removed from the user $UPN")
                }
            catch
                {
                    [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", "Something went wrong.")
                }
        }      
})

# ---------------------------------------------------------------------
# Action after clicking on Add Licence button
# ---------------------------------------------------------------------

$Add_Licenses_btn.Add_Click({
    $UPN = $Get_Office_User_Infos.UserPrincipalName
    $Location = $Get_Office_User_Infos.Office
    $License = $Licenses_List.SelectedItem

    if ($Licenses_List.SelectedIndex -eq -1)
        {
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", "Select a license.")
            return
        }
    $result = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window, "License Assignation", "Do you want to assign the License $License ?", [ITCore.UI.DialogStyle]::AffirmativeAndNegative)
    if ($result -ne "Affirmative") { return }
    try
        {
            Add-ITCoreM365License -Upn $UPN -License $License -Office $Location
            if (-not $Global:ITCoreDryRun)
                {
                    $License_value = New-Object PSObject
                    $License_value = $License_value | Add-Member License $License -PassThru
                    $Office_DatagGrid_License.Items.Add($License_value) > $null
                    $Licenses_List.Items.Remove($License)
                }
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Success", "The License $License has been assigned to the user $UPN")
        }
    catch
        {
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Can not assign the license.`n`n$($_.Exception.Message)")
        }
})
# ---------------------------------------------------------------------
# Action after clicking on check computer properties
# ---------------------------------------------------------------------

$Check_Computer_btn.Add_Click({
$MyComputer = $Computer_TxtBox.Text.ToString()
$Computer_DatagGrid_Groups.items.Clear()
$lookup = Find-ITCoreComputer -Text $MyComputer
$MyComputer = $lookup.Pattern
switch ($lookup.Status)
    {
        'Empty'
            {
                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Please select a computer.")
                return
            }
        'Found'
            {
                $Global:Get_Computer_Infos = $lookup.Computers[0]
                Computer_Found_Custo
            }
        'Multiple'
            {
                $Global:Get_Computer_Infos = $lookup.Computers
                Warning_Computers_Block
                $Computer_Warning_Label.Content = (T "Several entries have been found for $MyComputer")
                $DatagGrid_MultiComputers.Visibility = "Visible"
                ForEach ($Comp in $lookup.Computers)
                    {
                        $Computers_values = New-Object PSObject
                        $Computers_values = $Computers_values | Add-Member Name $Comp.Name -passthru
                        $Computers_values = $Computers_values | Add-Member IP $Comp.IPv4Address -passthru
                        $Computers_values = $Computers_values | Add-Member OS $Comp.OperatingSystemVersion -passthru
                        $DatagGrid_Computers.Items.Add($Computers_values) > $null
                    }
            }
        'NotFound'
            {
                $Global:Get_Computer_Infos = $null
                Clear_Computer_Datas
                Warning_Computers_Block
                $Computer_Warning_Label.Content = (T "Can not find the computer $MyComputer")
                $DatagGrid_MultiComputers.Visibility = "Collapsed"
            }
        default
            {
                Write-ITCoreLog -Level WARN -Message "Computer lookup failed : $($lookup.Message)"
                Warning_Computers_Block
                $Computer_Warning_Label.Content = (T "Error with the command")
            }
    }
$Main_Window.Activate()
$Main_Window.Show()
})

############################################################################################################
# 								CHECK USER / COMPUTER FROM DATAGRID PART
############################################################################################################

# ---------------------------------------------------------------------
# Action after clicking onthe user datagrid
# ---------------------------------------------------------------------

$DatagGrid_Users.Add_MouseDoubleClick({
    ForEach ($Selected_item in $DatagGrid_Users.Selecteditems)
        {	
            $LogonAccount = $Selected_item.Account
        }

    $Global:Get_User_Infos = Get-ADUser -Filter {(SamAccountName -like $LogonAccount)} -properties *
    User_Found_Custo											
})

# ---------------------------------------------------------------------
# Action after clicking onthe computer datagrid
# ---------------------------------------------------------------------

$DatagGrid_Computers.Add_MouseDoubleClick({
    ForEach ($Selected_item in $DatagGrid_Computers.Selecteditems)
        {	
            $Computer = $Selected_item.Name
        }

    $Global:Get_Computer_Infos = Get-ADComputer -Filter {(name -like $Computer)} -properties *	
    Computer_Found_Custo											
})

# ---------------------------------------------------------------------
# Action after clicking onthe user datagrid
# ---------------------------------------------------------------------

$Offboarding_DatagGrid_Users.Add_MouseDoubleClick({
	ForEach ($Selected_item in $Offboarding_DatagGrid_Users.Selecteditems)
		{	
			$OffboardingAccount = $Selected_item.Account
		}

	$Global:Get_Offboarding_User_Infos = Get-ADUser -Filter {(SamAccountName -like $OffboardingAccount)} -properties *
	Offboarding_User_Found_Custo											
})

# ---------------------------------------------------------------------
# Action after clicking onthe Office datagrid
# ---------------------------------------------------------------------

$Office_DatagGrid_Users.Add_MouseDoubleClick({
    ForEach ($Selected_item in $Office_DatagGrid_Users.Selecteditems){
        $OfficeAccount = $Selected_item.UPN
    }

    $Global:Get_Office_User_Infos = Get-ITCoreM365User -Upn $OfficeAccount
    Office_User_Found_Custo
})

# ---------------------------------------------------------------------
# Action after clicking onthe User Licnese datagrid
# ---------------------------------------------------------------------

$Office_DatagGrid_License.Add_MouseDoubleClick({
    $Licenses_List.items.Clear()
    ForEach ($Selected_item in $Office_DatagGrid_License.Selecteditems){
        $OfficeLicense = $Selected_item.License
    }

    $Licenses_List.Items.Add($OfficeLicense)
    $Licenses_List.SelectedItem = $OfficeLicense

    $Licenses_List.IsEnabled = $False
    $Add_Licenses_btn.Visibility = "Collapsed"
    $Remove_Licenses_btn.Visibility = "Visible"
})

############################################################################################################
# 								EXPORT INFOS PART
############################################################################################################

# ---------------------------------------------------------------------
# Action after clicking on the export user informations
# ---------------------------------------------------------------------

$Export_User_Values.Add_Click({
$tmp_folder = $env:TEMP	
$Users_Infos_TXT = "$tmp_folder\ITCore_Infos_$MyUser.txt"

If ($User_TxtBox.Text -eq "")
    {
        [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Please select a user.")						
    }
Else
    {		
        $Global:Users_Infos_To_Export = @{
        'SamAccountName' = $Get_User_Infos.SamAccountName
        'FullName' = $Get_User_Infos.Name
        'UserOU' = $Get_User_Infos.DistinguishedName	
        'LastLogOn' = $Get_User_Infos.LastLogonDate	
        'IsLocked' = $Get_User_Infos.LockedOut					
        'Dept' = $Get_User_Infos.Department	 
        'IsEnabled' = $Get_User_Infos.Enabled			
        'LastBadPWD' = $Get_User_Infos.LastBadPasswordAttempt									
        'Mail' = $Get_User_Infos.Mail	
        'Office' = $Get_User_Infos.Office	
        'IsPWDExpired' = $Get_User_Infos.PasswordExpired									
        'PWDLastChange' = $Get_User_Infos.PasswordLastSet		
        'WhenChanged' = $Get_User_Infos.WhenChanged									
        'WhenCreated' = $Get_User_Infos.WhenCreated	
        'CannotChangePassword' = $Get_User_Infos.CannotChangePassword						
        }
        New-Object -Type PSObject -Property $Users_Infos_To_Export		
        $Users_Infos_To_Export | out-file $Users_Infos_TXT			
        invoke-item $Users_Infos_TXT		
    }
})

# ---------------------------------------------------------------------
# Action after clicking on the export computer informations
# ---------------------------------------------------------------------
    
$Computer_Export_Values.Add_Click({
$tmp_folder = $env:TEMP	
$Computer_Infos_TXT = "$tmp_folder\ITCore_Infos_$MyComputer.txt"

If ($Computer_TxtBox.Text -eq "")
    {
        [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Please select a user.")						
    }
Else
    {
        $Global:Computer_Infos_To_Export = @{
        'FullName' = $Get_Computer_Infos.Name
        'OU' = $Get_Computer_Infos.DistinguishedName	
        'LastLogOn' = $Get_Computer_Infos.LastLogonDate	
        'IsLocked' = $Get_Computer_Infos.LockedOut					
        'SID' = $Get_Computer_Infos.SID	 
        'IsEnabled' = $Get_Computer_Infos.Enabled			
        'OSVersion' = $Get_Computer_Infos.OperatingSystemVersion	
        'OS' = $Get_Computer_Infos.OperatingSystem									
        'ServicePack' = $Get_Computer_Infos.OperatingSystemServicePack									
        'Location' = $Get_Computer_Infos.Location	
        'Description' = $Get_Computer_Infos.Description	
        
        'IP' = $Get_Computer_Infos.IPv4Address	
        'DNSHostName' = $Get_Computer_Infos.DNSHostName	
        'IsPWDExpired' = $Get_Computer_Infos.PasswordExpired									
        'PWDLastChange' = $Get_Computer_Infos.PasswordLastSet		
        'WhenChanged' = $Get_Computer_Infos.WhenChanged									
        'WhenCreated' = $Get_Computer_Infos.WhenCreated	
        'ObjectCategory' = $Get_Computer_Infos.ObjectCategory			
        'CanonicalName' = $Get_Computer_Infos.CanonicalName			
        'PrimaryGroup' = $Get_Computer_Infos.PrimaryGroup			 
        }
        New-Object -Type PSObject -Property $Computer_Infos_To_Export		
        $Computer_Infos_To_Export | out-file $Computer_Infos_TXT			
        invoke-item $Computer_Infos_TXT	
    }
})

# ---------------------------------------------------------------------
# Action after clicking on Check All
# ---------------------------------------------------------------------

$Check_All.Add_Click({
    if($Check_All.IsChecked -eq "True")
        {
            $Remove_AD_User.IsChecked = $True
            $Remove_AD_Computer.IsChecked = $True
            $Lock_Redmine.IsChecked = $True
            $Remove_From_Firewall.IsChecked = $True
            $Remove_Office.IsChecked = $True
            $Lock_Slack.IsChecked = $True
            foreach ($c in $Global:CustomOffboardingChecks) { $c.IsChecked = $True }
        }
    else
        {
            $Remove_AD_User.IsChecked = $False
            $Remove_AD_Computer.IsChecked = $False
            $Lock_Redmine.IsChecked = $False
            $Remove_From_Firewall.IsChecked = $False
            $Remove_Office.IsChecked = $False
            $Lock_Slack.IsChecked = $False
            foreach ($c in $Global:CustomOffboardingChecks) { $c.IsChecked = $False }
        }
})

#cambia el estado de check all si una deja de estarlo
$Remove_AD_User.Add_Click({
    if( $Remove_AD_User.IsChecked -eq $False)
        {
            $Check_All.IsChecked = $False
        }
})

$Remove_AD_Computer.Add_Click({
    if( $Remove_AD_Computer.IsChecked -eq $False)
        {
            $Check_All.IsChecked = $False
        }
})

$Lock_Redmine.Add_Click({
    if( $Lock_Redmine.IsChecked -eq $False)
        {
            $Check_All.IsChecked = $False
        }
})

$Remove_From_Firewall.Add_Click({
    if( $Remove_From_Firewall.IsChecked -eq $False)
        {
            $Check_All.IsChecked = $False
        }
})

$Remove_Office.Add_Click({
    if( $Remove_Office.IsChecked -eq $False)
        {
            $Check_All.IsChecked = $False
        }
})

$Lock_Slack.Add_Click({
    if( $Lock_Slack.IsChecked -eq $False)
        {
            $Check_All.IsChecked = $False
        }
})

############################################################################################################
# 											ENABLE / DISABLE ACCOUNT PART
############################################################################################################

# ---------------------------------------------------------------------
# Action after clicking on enable user account
# ---------------------------------------------------------------------

# The steps the administrator ticked, as ids understood by Invoke-ITCoreOffboarding
function Get-OffboardingSelectedSteps
{
    $steps = @()
    if ($Remove_AD_User.IsChecked -eq $true) { $steps += 'ad-user' }
    if ($Remove_AD_Computer.IsChecked -eq $true) { $steps += 'computers' }
    if (($Remove_From_Firewall.IsChecked -eq $true) -and (Test-ITCoreIntegration 'firewalls')) { $steps += 'firewall' }
    if (($Lock_Redmine.IsChecked -eq $true) -and (Test-ITCoreIntegration 'redmine')) { $steps += 'redmine' }
    if (($Remove_Office.IsChecked -eq $true) -and (Test-ITCoreIntegration 'office365')) { $steps += 'office365' }
    if ($Preserve_Mailbox.IsChecked -eq $true -and $Preserve_Mailbox.Visibility -eq 'Visible') {
        $steps = @($steps | Where-Object { $_ -ne 'office365' }) + 'mailbox'
    }
    if (($Lock_Slack.IsChecked -eq $true) -and (Test-ITCoreIntegration 'slack')) { $steps += 'slack' }
    foreach ($cb in @(Get-ITCoreCheckedCustom)) { $steps += ('custom:' + $cb.Tag.id) }
    return @($steps)
}

$User_Enable_Account.Add_Click({
    $User = $Get_Offboarding_User_Infos.SamAccountName
    Initialize-ITCoreAdminCredential
    $steps = @(Get-OffboardingSelectedSteps)
    $alreadyDisabled = $Get_Offboarding_User_Infos.Enabled -eq $false
    If (($Get_Offboarding_User_Infos.Enabled) -eq "True" -or ($alreadyDisabled -and $steps -contains 'mailbox'))
        {
            if ($alreadyDisabled) { $steps = @('mailbox') }
            if ($steps.Count -eq 0)
                {
                    [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Can not disable the account.`nCheck that you selected an option.")
                    return
                }

            # One summary instead of one question per step
            $list = ($steps | ForEach-Object { "  - " + (T (Get-ITCoreOffboardingStepLabel $_)) }) -join "`n"
            if ($steps -contains 'mailbox') {
                $mailbox = if ($Get_Offboarding_User_Infos.UserPrincipalName) { $Get_Offboarding_User_Infos.UserPrincipalName } else { $User + $Global:MailSuffix }
                $list += "`n" + ((T "Mailbox: {0}") -f $mailbox)
            }
            $mode = if ($Global:ITCoreDryRun) { "Dry-run is ON: nothing will be changed." } else { "These changes are applied now." }
            $answer = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window, "Offboarding of $User", "Steps:`n$list`n`n$mode", [ITCore.UI.DialogStyle]::AffirmativeAndNegative)
            if ($answer -ne 'Affirmative') { return }

            try
                {
                    Set-ITCoreBusy $true
                    $target = [pscustomobject]@{ Sam = $User; Upn = [string]$Get_Offboarding_User_Infos.UserPrincipalName; Mail = [string]$Get_Offboarding_User_Infos.Mail }
                    $results = @(Invoke-ITCoreOffboarding -User $target -Steps $steps)
                }
            catch
                {
                    [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", "The offboarding was not started.`n`n$($_.Exception.Message)")
                    return
                }
            finally { Set-ITCoreBusy $false }

            $marks = @{ Done = '[OK]  '; DryRun = '[DRY] '; Skipped = '[--]  '; Error = '[FAIL]' }
            $report = ($results | ForEach-Object {
                    $line = $marks[$_.Status] + " " + (T (Get-ITCoreOffboardingStepLabel $_.Step))
                    if ($_.Detail) { $line += "`n        " + (T $_.Detail) }
                    $line
                }) -join "`n"
            $failed = @($results | Where-Object { $_.Status -eq 'Error' }).Count
            $title = if ($failed -gt 0) { "Warning" } elseif ($Global:ITCoreDryRun) { "Dry run" } else { "Success" }
            [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window, $title, "Offboarding of $User finished.`n`n$report")
        }
    Else #Enable User Account if the account is disabled
        {
            $result = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window,"Enable account","Do you want to enable the account $User ?",[ITCore.UI.DialogStyle]::AffirmativeAndNegative)
            If($result -eq "Affirmative")
                {
                    Try
                        {
                            Enable-ITCoreEmployee -User $User
                            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Success", "Account $User has been successfully enabled and moved to Employees OU")
                        }
                    Catch
                        {
                            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", "Can not enable the account.`n`n$($_.Exception.Message)")
                        }
                }
        }
    $Main_Window.Activate()
    $Main_Window.Show()
})

# ---------------------------------------------------------------------
# Action after clicking on enable computer account
# ---------------------------------------------------------------------

$Computer_Enable_Account.Add_Click({
	$computer = $Get_Computer_Infos.Name
	$Account_Status = $Get_Computer_Infos.Enabled

	Initialize-ITCoreAdminCredential			

	If (($Get_Computer_Infos.Enabled) -eq "True")	
		{
			$okAndCancel = [ITCore.UI.DialogStyle]::AffirmativeAndNegative
			$result = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window,"Disable account","Do you want to disable the computer $computer ?",$okAndCancel)
			If($result -eq "Affirmative")
				{
					Try	
						{
						
							Disable-ITCoreComputer -Name $computer
								
							[ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Success :-)", "Computer $computer has been successfully disabled and moved to Disabled Domain Computers OU")																											
						}
					Catch
						{
							[ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Can not disable the account.`n`nCheck your rights or go to the admin part.")																			
						}
				}
			Else
				{
				}					
		}
	Else
		{
			$okAndCancel = [ITCore.UI.DialogStyle]::AffirmativeAndNegative
			$result = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window,"Enable account","Do you want to enable the computer $computer ?",$okAndCancel)
			If($result -eq "Affirmative")
				{
					Try	
						{
							Enable-ITCoreComputer -Name $computer
								
							[ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Success :-)", "Computer $computer has been successfully enabled and moved to Domain Computers OU")																			
						}
					Catch
						{
							[ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Can not enable the account.`n`nCheck your rights or go to the admin part.")																									
						}
				}
			Else
				{
				}
		}
	$Computers_Window.Activate()
	$Computers_Window.Show()			
})

function Get-SelectedCountryConfig {
    if ($null -eq $User_Info_Country.SelectedItem) { return $null }
    $name = $User_Info_Country.SelectedItem.Content
    return ($Global:Config.onboarding.countries | Where-Object { $_.name -eq $name } | Select-Object -First 1)
}

# True when the selected country does not use the street/city/zip/mobile fields (e.g. fixed address)
function Test-CountryNoAddress {
    $c = Get-SelectedCountryConfig
    return (($null -ne $c) -and (-not $c.addressFields))
}

$User_Info_Country.add_SelectionChanged({
    param($sender, $args)
    $country = Get-SelectedCountryConfig
    if ($null -eq $country) { return }

    $User_Org_Company.Items.Clear()
    $User_Org_Group.Items.Clear()
    $User_Org_Office.Items.Clear()

    foreach ($companyName in @($country.companies)) { [void]$User_Org_Company.Items.Add($companyName) }
    [void]$User_Org_Group.Items.Add($country.code)
    $User_Org_Group.SelectedIndex = 0

    $addressFields = [bool]$country.addressFields
    $User_Org_Company.IsEnabled = $True
    $User_Info_Street.IsEnabled = $addressFields
    $User_Info_City.IsEnabled = $addressFields
    $User_Info_Zip.IsEnabled = $addressFields
    $User_Info_Notes.IsEnabled = $addressFields
    $User_Info_Mobile.IsEnabled = $addressFields
    $User_Info_State.Text = if ($addressFields) { "" } else { [string]$country.fixedState }
})

$User_Org_Company.add_SelectionChanged({
    param($sender, $args)
    $companyName = $sender.SelectedItem
    if (-not $companyName) { return }
    $company = $Global:Config.onboarding.companies | Where-Object { $_.name -eq $companyName } | Select-Object -First 1
    if ($null -eq $company) { return }

    $User_Org_Office.Items.Clear()
    if ($company.remote -eq $true) {
        $country = Get-SelectedCountryConfig
        if ($null -ne $country) {
            $pattern = $country.officePrefix + "-*-Remote"
            $Remote_Locations = Get-ADUser -SearchBase $Global:Config.ou.employees -Filter * -Properties physicalDeliveryOfficeName | Sort-Object -Unique physicalDeliveryOfficeName
            foreach ($loc in $Remote_Locations) {
                if ($loc.physicalDeliveryOfficeName -like $pattern) {
                    [void]$User_Org_Office.Items.Add($loc.physicalDeliveryOfficeName)
                }
            }
        }
        $User_Org_Office.IsEnabled = $True
    }
    else {
        [void]$User_Org_Office.Items.Add($company.office)
        $User_Org_Office.SelectedIndex = 0
        $User_Org_Office.IsEnabled = $False
    }
})

#UI changes depending on the department
$User_Org_Department.add_SelectionChanged({
    param($sender, $args)
    $code = $sender.SelectedItem.Content
    $dept = $Global:Config.onboarding.departments | Where-Object { $_.code -eq $code } | Select-Object -First 1
    if ($null -eq $dept) { return }

    $User_Org_Title.Items.Clear()
    $User_Org_Manager.Items.Clear()
    foreach ($title in @($dept.titles)) { [void]$User_Org_Title.Items.Add($title) }
    foreach ($mgr in @($dept.managers)) { [void]$User_Org_Manager.Items.Add($mgr) }
    $User_Org_Manager.SelectedIndex = 0

    $User_Org_Title.IsEnabled = $True
    $User_Org_Manager.IsEnabled = (@($dept.managers).Count -gt 1)
})
# ---------------------------------------------------------------------
# Onboarding. The rules (names, address options, password, creation) live in src\AD\Naming.ps1 and
# src\AD\Onboarding.ps1; this part only reads the form and shows the results.
# ---------------------------------------------------------------------
$Global:OnboardingOptionsFor = $null

function Get-OnboardingOffice
{
    if (-not [string]::IsNullOrWhiteSpace($User_Org_Office.Text)) { return $User_Org_Office.Text }
    return [string]$User_Org_Office.SelectedItem
}

function Get-OnboardingSpec($Option, $Password)
{
    $country = $Global:Config.onboarding.countries | Where-Object { $_.code -eq $User_Org_Group.SelectedItem } | Select-Object -First 1
    $attributes = @{
        DisplayName                = $Option.DisplayName
        physicalDeliveryOfficeName = (Get-OnboardingOffice)
        telephoneNumber            = [string]$Global:Config.onboarding.companyPhone
        mail                       = $Option.Mail
        l                          = $User_Info_City.Text
        c                          = [string]$User_Org_Group.SelectedItem
        info                       = $User_Info_Notes.Text
        title                      = [string]$User_Org_Title.SelectedItem
        department                 = [string]$User_Org_Department.SelectedItem.Content
        company                    = [string]$User_Org_Company.SelectedItem
        proxyAddresses             = "SMTP:" + $Option.Mail
    }
    if (-not (Test-CountryNoAddress))
        {
            $attributes['StreetAddress'] = $User_Info_Street.Text
            $attributes['st']            = $User_Info_State.Text
            $attributes['PostalCode']    = $User_Info_Zip.Text
            $attributes['Mobile']        = $User_Info_Mobile.Text
        }
    [pscustomobject]@{
        Name        = $Option.Name
        GivenName   = $Option.GivenName
        Surname     = $Option.Surname
        Sam         = $Option.Sam
        Upn         = $Option.Upn
        Mail        = $Option.Mail
        Password    = $Password.Secure
        Path        = $Global:Config.ou.employees
        GroupDn     = "CN=" + $country.groupName + "," + $Global:Config.onboarding.groupContainer
        ManagerName = [string]$User_Org_Manager.SelectedItem
        Attributes  = $attributes
    }
}

function Start-OnboardingCreate($Option)
{
    Initialize-ITCoreAdminCredential
    $sam = $Option.Sam

    if ($Global:ITCoreDryRun) {
        Write-ITCoreLog -Level DRYRUN -Message "Create user : $sam (no changes made)"
        [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Dry run", "Dry-run mode is on. The user $sam was NOT created.")
        return
    }
    if ($Global:ITCoreRole -eq 'readonly') {
        [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", "Your role is read-only: users cannot be created.")
        return
    }
    try { Assert-ITCoreCanWrite 'Create user' }
    catch { [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", $_.Exception.Message); return }

    $length = if ($Global:Config.onboarding.initialPasswordLength) { [int]$Global:Config.onboarding.initialPasswordLength } else { 14 }
    $password = New-ITCoreInitialPassword -Length $length -Prefix ([string]$Global:Config.onboarding.initialPasswordPrefix)
    $spec = Get-OnboardingSpec -Option $Option -Password $password

    $lines = @(
        "Name: $($spec.Name)",
        "User: $($spec.Sam)   Mail: $($spec.Mail)"
    )
    if ($spec.Upn -ne $spec.Mail) { $lines += "Sign-in name: $($spec.Upn)" }
    $lines += @(
        "Department: $($spec.Attributes.department)   Title: $($spec.Attributes.title)",
        "Company: $($spec.Attributes.company)   Office: $($spec.Attributes.physicalDeliveryOfficeName)",
        "Manager: $($spec.ManagerName)",
        "OU: $($spec.Path)",
        "Group: $($spec.GroupDn)",
        "",
        "The user must change the password at first sign-in."
    )
    $answer = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window, "Create this account?", ($lines -join "`n"), [ITCore.UI.DialogStyle]::AffirmativeAndNegative)
    if ($answer -ne 'Affirmative') { return }

    try
        {
            $r = New-ITCoreEmployee -Spec $spec
            $User_Info_Password.Text = $password.Plain
            $User_Info_Password.IsEnabled = $true
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Success :-)", "The user account $($r.Sam) has been successfully created. Copy the password now: it is not stored.")
            if ($r.Warnings.Count -gt 0) {
                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", ("The account was created, but:`n" + ($r.Warnings -join "`n")))
            }
        }
    catch
        {
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Error", "Can not create the employee's account.`n`n$($_.Exception.Message)")
        }
}

# What the administrator sees under the name box (depends on how the configuration reads three-word names)
function Update-OnboardingHint
{
    $settings = Get-ITCoreNamingSettings
    $rule = if ($settings.ThreeWordNames -eq 'middle') { (T "With three words, the middle one is a second given name.") } else { (T "With three words, the last two are surnames.") }
    $Onboarding_Name_Hint.Text = $rule + " " + (T "For other cases use a comma between given names and surnames: Maria Jose, de la Cruz Lopez")
}

function Clear-OnboardingOptions
{
    $Global:OnboardingOptionsFor = $null
    $Onboarding_Mail_Choice.Items.Clear()
    $Onboarding_Mail_Choice.IsEnabled = $false
    $Onboarding_Mail_Status.Content = ""
}

# Looks for the address options in the background and fills the list
function Update-OnboardingOptions
{
    $text = $Onboarding_TxtBox.Text.Trim()
    if ($text -eq "") { Clear-OnboardingOptions; return }
    if ($Global:OnboardingOptionsFor -eq $text) { return }
    if (Test-ITCoreBackgroundBusy -Key 'naming') { return }

    $settings = Get-ITCoreNamingSettings
    try { [void](Split-ITCorePersonName -FullName $text -ThreeWordNames $settings.ThreeWordNames) }
    catch
        {
            Clear-OnboardingOptions
            $Onboarding_Mail_Status.Content = (T $_.Exception.Message)
            return
        }

    $Onboarding_Mail_Status.Content = (T "Searching...")
    $Global:OnboardingAsking = $text
    try
        {
            Start-ITCoreBackground -Key 'naming' -ArgumentList $text, $settings -Script {
                param($name, $settings)
                Get-ITCoreNameOptions -FullName $name -Settings $settings
            } -OnSuccess {
                param($options)
                $options = @($options | Where-Object { $_ })
                if ($Onboarding_TxtBox.Text.Trim() -ne $Global:OnboardingAsking) { return }
                $Onboarding_Mail_Choice.Items.Clear()
                $firstFree = -1
                foreach ($o in $options)
                    {
                        $item = New-Object System.Windows.Controls.ComboBoxItem
                        $label = $o.Mail
                        if ($o.Kind -eq 'alternative') { $label = (T "{0}  (alternative)").Replace("{0}", $o.Mail) }
                        if (-not $o.Available) { $label = (T "{0}  (not available: {1})").Replace("{0}", $o.Mail).Replace("{1}", (T $o.Reason)); $item.IsEnabled = $false }
                        $item.Content = $label
                        $item.Tag = $o
                        [void]$Onboarding_Mail_Choice.Items.Add($item)
                        if ($o.Available -and $firstFree -lt 0) { $firstFree = $Onboarding_Mail_Choice.Items.Count - 1 }
                    }
                $Global:OnboardingOptionsFor = $Global:OnboardingAsking
                if ($firstFree -ge 0)
                    {
                        $Onboarding_Mail_Choice.IsEnabled = $true
                        $Onboarding_Mail_Choice.SelectedIndex = $firstFree
                        $free = @($options | Where-Object { $_.Available }).Count
                        $Onboarding_Mail_Status.Content = (T ("{0} address(es) available. Choose one and press the button to create the account." -f $free))
                    }
                else
                    {
                        $Onboarding_Mail_Choice.IsEnabled = $false
                        $Onboarding_Mail_Status.Content = (T "No address is available for this name. Try a comma to separate given names and surnames, or add formats in the configuration.")
                    }
            } -OnError {
                param($message)
                Clear-OnboardingOptions
                $Onboarding_Mail_Status.Content = (T $message)
            }
        }
    catch { $Onboarding_Mail_Status.Content = (T $_.Exception.Message) }
}

$Onboarding_TxtBox.Add_TextChanged({ if ($Global:OnboardingOptionsFor -and $Onboarding_TxtBox.Text.Trim() -ne $Global:OnboardingOptionsFor) { Clear-OnboardingOptions } })
$Onboarding_TxtBox.Add_LostFocus({ Update-OnboardingOptions })
$Onboarding_TxtBox.Add_KeyDown({ param($sender, $e) if ($e.Key -eq [System.Windows.Input.Key]::Return) { Update-OnboardingOptions } })

$Check_Onboarding_btn.Add_Click({
    $name = $Onboarding_TxtBox.Text.Trim()
    if ($name -eq "")
        {
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", "Please type the full name of the employee.")
            return
        }
    # The addresses are looked up first; the button is pressed again to create.
    $chosen = $Onboarding_Mail_Choice.SelectedItem
    if (($Global:OnboardingOptionsFor -ne $name) -or ($null -eq $chosen) -or (-not $Onboarding_Mail_Choice.IsEnabled))
        {
            Update-OnboardingOptions
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", "Choose the e-mail address from the list, then press the button again.")
            return
        }
    $option = $chosen.Tag
    if ($User_Info_Country.SelectedIndex -eq -1)
        {
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", "Select a Country.")
            Warning_Onboarding_Block
            return
        }
    $missing = ($User_Org_Company.SelectedIndex -eq -1) -or ($User_Org_Department.SelectedIndex -eq -1) -or ($User_Org_Manager.SelectedIndex -eq -1) -or ($User_Org_Group.SelectedIndex -eq -1) -or ($User_Org_Title.SelectedIndex -eq -1)
    if (-not (Test-CountryNoAddress))
        {
            $missing = $missing -or ($User_Info_Street.Text -eq "") -or ($User_Info_City.Text -eq "") -or ($User_Info_State.Text -eq "") -or ($User_Info_Zip.Text -eq "") -or ($User_Info_Notes.Text -eq "") -or ($User_Info_Mobile.Text -eq "")
        }
    else { $missing = $missing -or ($User_Org_Office.SelectedIndex -eq -1 -and [string]::IsNullOrWhiteSpace($User_Org_Office.Text)) }
    if ($missing)
        {
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", "Fill in all the required information.")
            Warning_Onboarding_Block
            return
        }
    Start-OnboardingCreate $option
})
############################################################################################################
# REPORTS AND BULK (CSV)
############################################################################################################

function Set-ITCoreBusy([bool]$Busy)
{
    if ($Busy) { $Main_Window.Cursor = [System.Windows.Input.Cursors]::Wait } else { $Main_Window.Cursor = $null }
    # let WPF paint the new status before a long AD query blocks the thread
    $Main_Window.Dispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
}

$Global:ReportData = @()      # rows returned by the last run
$Global:ReportShown = @()     # rows on screen (after the filter); this is what Export saves
$Global:ReportKind = 'User'   # what the Account column holds for the report that ran: User or Computer
$Global:ReportRan = $false
$Global:ReportTime = ''
$Report_Grid.add_AutoGeneratingColumn({
    param($s, $e)
    $e.Column.Header = (T ([string]$e.PropertyName))
    $e.Column.Width = New-Object System.Windows.Controls.DataGridLength(1, [System.Windows.Controls.DataGridLengthUnitType]::Star)
    $e.Column.MinWidth = 90
})
$Bulk_Grid.add_AutoGeneratingColumn({
    param($s, $e)
    if ($e.PropertyName -eq 'Spec') { $e.Cancel = $true; return }
    $e.Column.Header = (T ([string]$e.PropertyName))
})
function Get-SelectedReportDefinition
{
    $id = if ($Report_Type.SelectedItem) { [string]$Report_Type.SelectedItem.Uid } else { '' }
    return (Get-ITCoreReportCatalog | Where-Object { $_.Id -eq $id } | Select-Object -First 1)
}
function Update-ReportView
{
    $filter = [string]$Report_Filter.Text
    $rows = @(Select-ITCoreReportRows -Data $Global:ReportData -Filter $filter)
    $Global:ReportShown = $rows
    $Report_Grid.ItemsSource = $null
    $Report_Grid.ItemsSource = $rows
    if (-not $Global:ReportRan)
        {
            $Report_Empty.Visibility = "Collapsed"
            return
        }
    if ($rows.Count -eq 0)
        {
            $Report_Empty.Text = if ($Global:ReportData.Count -gt 0) { (T "No row matches the filter.") } else { (T "No results.") }
            $Report_Empty.Visibility = "Visible"
        }
    else { $Report_Empty.Visibility = "Collapsed" }
    if ($filter.Trim()) { $Report_Status.Content = (T ("{0} of {1} result(s)" -f $rows.Count, $Global:ReportData.Count)) }
    else { $Report_Status.Content = (T ("{0} result(s) - {1}" -f $rows.Count, $Global:ReportTime)) }
    # a report that hit the row cap says so, otherwise the list looks complete
    if (($Global:ReportData.Count -ge (Get-ITCoreReportMaxRows)) -and -not $filter.Trim()) { $Report_Status.Content = [string]$Report_Status.Content + " - " + (T ("Limited to {0} rows" -f $Global:ReportData.Count)) }
}
function Update-ReportSelection
{
    $def = Get-SelectedReportDefinition
    if ($null -eq $def) { return }
    $Report_Restore_btn.Visibility = if ($def.Kind -eq 'Deleted' -and (Test-ITCoreCanShowRecycleBin)) { 'Visible' } else { 'Collapsed' }
    $Report_Restore_btn.IsEnabled = $false
    $Report_Description.Text = (T ([string]$def.Description))
    if ($def.ParamLabel)
        {
            $Report_Param_Block.Visibility = "Visible"
            $Report_Days_Label.Content = (T ([string]$def.ParamLabel))
            $Report_Days.Text = [string]$def.Default
        }
    else { $Report_Param_Block.Visibility = "Collapsed" }
    # a different report starts with an empty list, so an export never mixes two reports
    $Global:ReportData = @()
    $Global:ReportRan = $false
    $Report_Filter.Text = ""
    Update-ReportView
    $Report_Status.Content = (T "Choose a report and press Run.")
}
$Report_Type.add_SelectionChanged({ Update-ReportSelection })
$Report_Filter.Add_TextChanged({ Update-ReportView })
$Report_Grid.Add_SelectionChanged({
    $Report_Restore_btn.IsEnabled = ($Report_Restore_btn.Visibility -eq 'Visible' -and $null -ne $Report_Grid.SelectedItem -and -not (Test-ITCoreBackgroundBusy -Key 'report'))
})
$Report_Restore_btn.Add_Click({
    $row = $Report_Grid.SelectedItem
    if (-not $row -or -not (Test-ITCoreCanShowRecycleBin) -or (Test-ITCoreBackgroundBusy -Key 'report')) { return }
    if ((Get-SelectedReportDefinition).Kind -ne 'Deleted') { return }
    $detail = (T "Restore {0} to its original location?") -f $row.Name
    $detail += "`n$($row.OriginalParent)`n`n" + (T "Review the account status and group memberships after recovery.")
    if ($Global:ITCoreDryRun) { $detail += "`n" + (T "Dry-run is ON: nothing will be changed.") }
    $answer = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window, (T "Restore selected account"), $detail, [ITCore.UI.DialogStyle]::AffirmativeAndNegative)
    if ($answer -ne 'Affirmative') { return }
    $Global:ITCoreRestoreGuid = [string]$row.ObjectGuid
    $Report_Restore_btn.IsEnabled = $false
    $Report_Run_btn.IsEnabled = $false
    $Report_Type.IsEnabled = $false
    try {
        Start-ITCoreBackground -Key 'report' -ArgumentList $row.ObjectGuid, $row.OriginalParent -Script {
            param($objectGuid, $originalParent)
            Restore-ITCoreDeletedAccount -ObjectGuid $objectGuid -OriginalParent $originalParent -Confirm:$false
        } -OnSuccess {
            $Report_Run_btn.IsEnabled = $true
            $Report_Type.IsEnabled = $true
            if (-not $Global:ITCoreDryRun) { $Global:ReportData = @($Global:ReportData | Where-Object ObjectGuid -ne $Global:ITCoreRestoreGuid) }
            Update-ReportView
            $Report_Status.Content = if ($Global:ITCoreDryRun) { T "Dry-run is ON: nothing will be changed." } else { (T "Account restored.") }
        } -OnError {
            param($message)
            $Report_Run_btn.IsEnabled = $true
            $Report_Type.IsEnabled = $true
            $Report_Restore_btn.IsEnabled = $null -ne $Report_Grid.SelectedItem
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", $message)
        }
    }
    catch {
        $Report_Run_btn.IsEnabled = $true
        $Report_Type.IsEnabled = $true
        $Report_Restore_btn.IsEnabled = $true
        [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", $_.Exception.Message)
    }
})
$Report_Run_btn.Add_Click({
    $def = Get-SelectedReportDefinition
    if ($null -eq $def) { return }
    $days = 0
    if ($def.ParamLabel)
        {
            if ((-not [int]::TryParse($Report_Days.Text, [ref]$days)) -or ($days -lt 1) -or ($days -gt $def.Max))
                {
                    [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", ("Enter a number of days between 1 and {0}." -f $def.Max))
                    return
                }
        }
    if (Test-ITCoreBackgroundBusy -Key 'report') { return }
    $Global:ReportData = @()
    $Global:ReportRan = $false
    Update-ReportView
    $Report_Status.Content = (T "Running...")
    $Report_Run_btn.IsEnabled = $false
    $Report_Type.IsEnabled = $false
    $Global:ReportKind = [string]$def.Kind
    try
        {
            Start-ITCoreBackground -Key 'report' -ArgumentList $def.Id, $days -Script {
                param($id, $days)
                @(Invoke-ITCoreReport -Id $id -Days $days)
            } -OnSuccess {
                param($data)
                $Global:ReportData = @($data | Where-Object { $_ })
                $Global:ReportRan = $true
                $Global:ReportTime = (Get-Date -Format 'HH:mm')
                $Report_Filter.Text = ""
                Update-ReportView
                $Report_Run_btn.IsEnabled = $true
                $Report_Type.IsEnabled = $true
                Write-ITCoreLog -Message "Report run: $($Global:ReportData.Count) rows"
            } -OnError {
                param($message)
                $Report_Status.Content = (T "The report failed.")
                $Report_Run_btn.IsEnabled = $true
                $Report_Type.IsEnabled = $true
                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Can not run the report.`n`n$message")
            }
        }
    catch
        {
            $Report_Run_btn.IsEnabled = $true
            $Report_Type.IsEnabled = $true
            $Report_Status.Content = (T "The report failed.")
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Can not run the report.`n`n$($_.Exception.Message)")
        }
})
# Double-click a row: open that account in the Users or Computers tab and run that tab's own lookup
$Report_Grid.Add_MouseDoubleClick({
    $row = $Report_Grid.SelectedItem
    if (($null -eq $row) -or (-not $row.Account) -or $Global:ReportKind -in 'Event', 'Deleted') { return }
    if ($row.PSObject.Properties['Type'] -and ([string]$row.Type -ne 'user')) { return }
    if ($Global:ReportKind -eq 'Computer')
        {
            $MainTabs.SelectedItem = $Computer_Tab
            $Computer_TxtBox.Text = [string]$row.Account
            $Check_Computer_btn.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        }
    else
        {
            $MainTabs.SelectedItem = $User_Tab
            $User_TxtBox.Text = [string]$row.Account
            $Check_User_btn.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        }
})
$Report_Export_btn.Add_Click({
    if ((-not $Global:ReportShown) -or ($Global:ReportShown.Count -eq 0))
        {
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", "Run a report with results first.")
            return
        }
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Filter = "CSV file (*.csv)|*.csv"
    $dlg.FileName = "itcore-" + (Get-SelectedReportDefinition).Id + "-" + (Get-Date -Format 'yyyyMMdd-HHmm') + ".csv"
    if ($dlg.ShowDialog($Main_Window))
        {
            try
                {
                    Export-ITCoreReport -Data $Global:ReportShown -Path $dlg.FileName
                    [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Success :-)", "Report saved to $($dlg.FileName)")
                }
            catch
                {
                    [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", "Can not save the file.`n`n$($_.Exception.Message)")
                }
        }
})
Update-ReportSelection
$Global:BulkPlan = @()

function Update-BulkGrid
{
    $Bulk_Grid.ItemsSource = $null
    $Bulk_Grid.ItemsSource = $Global:BulkPlan
}

function Show-BulkLoadError([string]$Message)
{
    $Global:BulkPlan = @()
    Update-BulkGrid
    $Bulk_Browse_btn.IsEnabled = $true
    $Bulk_Status.Content = (T "The file was not loaded.")
    [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", $Message)
}

function Start-BulkPreview([string]$Path)
{
    if (Test-ITCoreBackgroundBusy -Key 'bulk') { return }
    $Bulk_Browse_btn.IsEnabled = $false
    $Bulk_Apply_btn.IsEnabled = $false
    $Bulk_File.Text = $Path
    $Bulk_Status.Content = (T "Validating CSV...")
    try {
        Start-ITCoreBackground -Key 'bulk' -ArgumentList $Path -Script {
            param($csvPath)
            Import-ITCoreBulkCsv -Path $csvPath
        } -OnSuccess {
            param($plan)
            $Global:BulkPlan = @($plan)
            Update-BulkGrid
            $ready = @($Global:BulkPlan | Where-Object { $_.Status -eq 'Ready' }).Count
            $count = $Global:BulkPlan.Count
            $Bulk_Status.Content = (T ("{0} row(s): {1} ready, {2} with problems." -f $count, $ready, ($count - $ready)))
            $Bulk_Apply_btn.IsEnabled = (($ready -gt 0) -and ($Global:ITCoreRole -notin 'readonly', 'delegated'))
            $Bulk_Browse_btn.IsEnabled = $true
            if ($Global:ITCoreRole -eq 'readonly') { $Bulk_Status.Content += (T " Your role is read-only, so Apply is disabled.") }
        } -OnError {
            param($message)
            Show-BulkLoadError $message
        }
    }
    catch { Show-BulkLoadError $_.Exception.Message }
}

$Bulk_Browse_btn.Add_Click({
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = "CSV file (*.csv)|*.csv"
    if ($dlg.ShowDialog($Main_Window)) { Start-BulkPreview -Path $dlg.FileName }
})

$Bulk_Apply_btn.Add_Click({
    $ready = @($Global:BulkPlan | Where-Object { $_.Status -eq 'Ready' })
    if ($ready.Count -eq 0) { return }
    if (Test-ITCoreBackgroundBusy -Key 'bulk') { return }
    $summary = ($ready | Group-Object Action | ForEach-Object { "{0} x {1}" -f $_.Count, $_.Name }) -join ", "
    $mode = if ($Global:ITCoreDryRun) { T "Dry-run is ON: nothing will be changed." } else { T "This changes Active Directory." }
    if ($ready[0].Action -eq 'CreateUser') {
        $mode += "`n" + (T "New accounts are created disabled. Reset their passwords before enabling them.")
    }
    $answer = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window, "Apply bulk file", "Apply $($ready.Count) action(s)?`n$summary`n`n$mode", [ITCore.UI.DialogStyle]::AffirmativeAndNegative)
    if ($answer -ne 'Affirmative') { return }

    $Bulk_Status.Content = (T "Applying...")
    $Bulk_Apply_btn.IsEnabled = $false
    $Bulk_Browse_btn.IsEnabled = $false
    try
        {
            # The plan rows are shared objects: the background task fills in each Result, the window reads them when it ends.
            Start-ITCoreBackground -Key 'bulk' -ArgumentList (, $Global:BulkPlan) -Script {
                param($plan)
                Invoke-ITCoreBulk -Plan $plan | Out-Null
            } -OnSuccess {
                param($ignored)
                Update-BulkGrid
                $ok = @($Global:BulkPlan | Where-Object { $_.Result -like 'OK*' -or $_.Result -like 'DryRun*' }).Count
                $failed = @($Global:BulkPlan | Where-Object { $_.Result -like 'Error*' }).Count
                $warnings = @($Global:BulkPlan | Where-Object { $_.Result -like 'Warning*' }).Count
                $Bulk_Status.Content = (T ("Finished: {0} done, {1} with warnings, {2} failed. See the Result column and the log." -f $ok, $warnings, $failed))
                $Bulk_Browse_btn.IsEnabled = $true
                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, $(if (($failed + $warnings) -eq 0) { "Success :-)" } else { "Warning" }), $Bulk_Status.Content)
            } -OnError {
                param($message)
                Update-BulkGrid
                $Bulk_Browse_btn.IsEnabled = $true
                $Bulk_Status.Content = (T "The file was not loaded.")
                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", $message)
            }
        }
    catch
        {
            $Bulk_Browse_btn.IsEnabled = $true
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", $_.Exception.Message)
        }
})

# ---------------------------------------------------------------------
# Global search (users and computers)
# ---------------------------------------------------------------------
function Start-GlobalSearch
{
    if (Test-ITCoreBackgroundBusy -Key 'search') { return }
    $text = $Search_Text.Text
    if ((ConvertTo-ITCoreSearchText $text).Length -lt 2)
        {
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Warning", "Type at least 2 characters to search.")
            return
        }
    $scope = @('All', 'Users', 'Computers')[[Math]::Max(0, $Search_Scope.SelectedIndex)]
    $Search_Status.Content = (T "Searching...")
    $Search_btn.IsEnabled = $false
    try
        {
            Start-ITCoreBackground -Key 'search' -ArgumentList $text, $scope -Script {
                param($text, $scope)
                Search-ITCoreDirectory -Text $text -Scope $scope
            } -OnSuccess {
                param($rows)
                $rows = @($rows | Where-Object { $_ })
                $Search_Grid.ItemsSource = $null
                $Search_Grid.ItemsSource = $rows
                $Search_Status.Content = if ($rows.Count -eq 0) { T "No results." } else { T ("{0} result(s)." -f $rows.Count) }
                $Search_btn.IsEnabled = $true
            } -OnError {
                param($message)
                $Search_Status.Content = (T "The search failed.")
                $Search_btn.IsEnabled = $true
                [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", $message)
            }
        }
    catch
        {
            $Search_btn.IsEnabled = $true
            [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", $_.Exception.Message)
        }
}

$Search_Grid.add_AutoGeneratingColumn({ param($s, $e) $e.Column.Header = (T ([string]$e.PropertyName)) })
$Search_btn.Add_Click({ Start-GlobalSearch })
$Search_Text.Add_KeyDown({ param($sender, $e) if ($e.Key -eq [System.Windows.Input.Key]::Return) { Start-GlobalSearch } })

# Double-click a result: open it in the Users or Computers tab and run that tab's own lookup
$Search_Grid.Add_MouseDoubleClick({
    $row = $Search_Grid.SelectedItem
    if ($null -eq $row) { return }
    if ($row.Type -eq 'User')
        {
            $MainTabs.SelectedItem = $User_Tab
            $User_TxtBox.Text = [string]$row.Account
            $Check_User_btn.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        }
    else
        {
            $MainTabs.SelectedItem = $Computer_Tab
            $Computer_TxtBox.Text = [string]$row.Account
            $Check_Computer_btn.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        }
})

# ---------------------------------------------------------------------
# Activity log tab: the audit log files, read back (src\Core\LogViewer.ps1)
# ---------------------------------------------------------------------
$Global:LogEntries = @()
$Log_Grid.add_AutoGeneratingColumn({
    param($s, $e)
    $e.Column.Header = (T ([string]$e.PropertyName))
    if ($e.PropertyName -eq 'Message') { $e.Column.Width = New-Object System.Windows.Controls.DataGridLength(1, [System.Windows.Controls.DataGridLengthUnitType]::Star) }
})
function Update-LogFilter
{
    $rows = @(Select-ITCoreReportRows -Data $Global:LogEntries -Filter $Log_Filter.Text)
    $Log_Grid.ItemsSource = $null
    $Log_Grid.ItemsSource = $rows
    $Log_Empty.Visibility = if ($rows.Count -eq 0) { "Visible" } else { "Collapsed" }
    $Log_Status.Content = if ($Global:LogEntries.Count -ge 5000) { (T "Showing the latest 5000 entries") } else { (T ("Entries shown: {0}" -f $rows.Count)) }
}
function Update-LogView
{
    try { $Global:LogEntries = @(Get-ITCoreLogEntries -Days ([int]$Log_Days.SelectedItem.Uid) -Group ([string]$Log_Group.SelectedItem.Uid) -Max 5000) }
    catch { $Global:LogEntries = @() }
    Update-LogFilter
}
$Log_Group.add_SelectionChanged({ Update-LogView })
$Log_Days.add_SelectionChanged({ Update-LogView })
$Log_Filter.Add_TextChanged({ Update-LogFilter })
$Log_Refresh_btn.Add_Click({ Update-LogView })
$Log_Folder_btn.Add_Click({
    $dir = Split-Path (Get-ITCoreLogPath) -Parent
    Start-Process -FilePath "explorer.exe" -ArgumentList "`"$dir`""
})
# open the tab -> show the latest entries (ignore selection changes that bubble up from combo boxes inside the tabs)
$MainTabs.Add_SelectionChanged({
    param($sender, $e)
    if (($e.OriginalSource -eq $MainTabs) -and ($MainTabs.SelectedItem -eq $Log_Tab)) { Update-LogView }
})
# ---------------------------------------------------------------------
# Onboarding lists tab: add, change and delete the choices of the Onboarding tab (src\Core\ListsEditor.ps1)
# ---------------------------------------------------------------------
$Global:ListsConfig = $null                                          # copy of the configuration file that is being edited
$Global:ListsOriginal = @{ countries = ''; companies = ''; departments = '' }   # key of the item on the form ('' = a new one)
foreach ($alias in $Global:ITCoreNameAliases.Keys) { [void]$Lists_Mail_Pattern.Items.Add([string]$alias) }
function Show-ListsError([string]$Message)
{
    [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Oops :-(", $Message)
}
function Find-ListsItem([string]$List, [string]$Key)
{
    $keyProp = $Global:ITCoreListKeys[$List]
    $ob = Get-ITCoreOnboardingSection -Config $Global:ListsConfig
    return (@($ob.$List) | Where-Object { [string]$_.$keyProp -ieq $Key } | Select-Object -First 1)
}
function Reset-ListsForms
{
    foreach ($k in 'countries', 'companies', 'departments') { $Global:ListsOriginal[$k] = '' }
    foreach ($b in $Lists_Country_Name, $Lists_Country_Code, $Lists_Country_Prefix, $Lists_Country_Group, $Lists_Country_State, $Lists_Company_Name, $Lists_Company_Office, $Lists_Department_Code, $Lists_Manager_Text, $Lists_Title_Text) { $b.Text = "" }
    $Lists_Country_Address.IsChecked = $true
    $Lists_Country_Companies.SelectedItems.Clear()
    $Lists_Company_Remote.IsChecked = $false
    $Lists_Company_Office.IsEnabled = $true
    $Lists_Managers.Items.Clear()
    $Lists_Titles.Items.Clear()
    foreach ($l in $Lists_Countries, $Lists_Companies, $Lists_Departments) { $l.SelectedIndex = -1 }
}
function Load-ListsEditor
{
    try { $Global:ListsConfig = Read-ITCoreConfigFile }
    catch { Show-ListsError $_.Exception.Message; return }
    $ob = Get-ITCoreOnboardingSection -Config $Global:ListsConfig
    $Lists_Enabled.IsChecked = ($ob.enabled -eq $true)
    $Lists_GroupContainer.Text = [string]$ob.groupContainer
    $Lists_CompanyPhone.Text = [string]$ob.companyPhone
    $Lists_PasswordPrefix.Text = [string]$ob.initialPasswordPrefix
    foreach ($pair in @(@($Lists_Countries, 'countries', 'name'), @($Lists_Companies, 'companies', 'name'), @($Lists_Departments, 'departments', 'code')))
        {
            $pair[0].Items.Clear()
            foreach ($i in @($ob.($pair[1]))) { [void]$pair[0].Items.Add([string]$i.($pair[2])) }
        }
    $Lists_Country_Companies.Items.Clear()
    foreach ($c in @($ob.companies)) { [void]$Lists_Country_Companies.Items.Add([string]$c.name) }
    $naming = $ob.naming
    $Lists_Mail_Options.Items.Clear(); $Lists_Mail_Fallbacks.Items.Clear()
    foreach ($o in @($naming.options)) { if ($o) { [void]$Lists_Mail_Options.Items.Add([string]$o) } }
    foreach ($o in @($naming.fallbacks)) { if ($o) { [void]$Lists_Mail_Fallbacks.Items.Add([string]$o) } }
    $Lists_Mail_ThreeWords.SelectedIndex = if ([string]$naming.threeWordNames -eq 'middle') { 1 } else { 0 }
    Reset-ListsForms
}
# the change was written: the rest of the program starts using it right away
function Complete-ListsSave([string]$SelectKey = '', $ListBox = $null)
{
    $Global:Config = Import-ITCoreConfig
    Initialize-OnboardingLists
    try { Clear_Onboarding_Datas } catch { }
    Load-ListsEditor
    if ($ListBox -and $SelectKey) { $ListBox.SelectedItem = $SelectKey }
    [ITCore.UI.Dialogs]::ShowMessageAsync($Main_Window, "Success :-)", "Saved.")
}
# Applies one change to a copy of the file, validates and writes it. Returns $true when it was saved.
function Save-ListsChange([scriptblock]$Change, [hashtable]$Vars = @{}, [string]$SelectKey = '', $ListBox = $null)
{
    try
        {
            Assert-ITCoreCanWrite 'Editing the lists'
            $work = Copy-ITCoreConfigObject -Config $Global:ListsConfig
            & $Change $work $Vars
            Save-ITCoreConfigFile -Config $work
        }
    catch
        {
            Show-ListsError $_.Exception.Message
            return $false
        }
    Complete-ListsSave -SelectKey $SelectKey -ListBox $ListBox
    return $true
}
function Confirm-ListsDelete([string]$List, [string]$Key)
{
    $text = "Do you want to delete $Key ?"
    if ($List -eq 'companies')
        {
            $used = (Get-ITCoreListItemUsage -Config $Global:ListsConfig -List companies -Key $Key) -join ", "
            if ($used) { $text = "Do you want to delete $Key ?`n`nIt will also be removed from these countries: $used" }
        }
    $answer = [ITCore.UI.Dialogs]::ShowModalMessageExternal($Main_Window, "Delete", $text, [ITCore.UI.DialogStyle]::AffirmativeAndNegative)
    return ($answer -eq "Affirmative")
}
# --- general
$Lists_General_Save_btn.Add_Click({
    [void](Save-ListsChange -Change {
        param($work)
        [void](Set-ITCoreOnboardingGeneral -Config $work -Enabled ($Lists_Enabled.IsChecked -eq $true) -GroupContainer $Lists_GroupContainer.Text -CompanyPhone $Lists_CompanyPhone.Text -InitialPasswordPrefix $Lists_PasswordPrefix.Text)
    })
})
# --- companies
$Lists_Companies.add_SelectionChanged({
    $key = [string]$Lists_Companies.SelectedItem
    if (-not $key) { return }
    $item = Find-ListsItem 'companies' $key
    if ($null -eq $item) { return }
    $Global:ListsOriginal.companies = [string]$item.name
    $Lists_Company_Name.Text = [string]$item.name
    $Lists_Company_Remote.IsChecked = ($item.remote -eq $true)
    $Lists_Company_Office.Text = [string]$item.office
})
$Lists_Company_Remote.Add_Click({ $Lists_Company_Office.IsEnabled = -not ($Lists_Company_Remote.IsChecked -eq $true) })
$Lists_Company_New_btn.Add_Click({ Reset-ListsForms; $Lists_Company_Name.Focus() })
$Lists_Company_Save_btn.Add_Click({
    $form = [pscustomobject]@{ name = $Lists_Company_Name.Text; remote = ($Lists_Company_Remote.IsChecked -eq $true); office = $Lists_Company_Office.Text }
    $orig = $Global:ListsOriginal.companies
    $name = $Lists_Company_Name.Text.Trim()
    [void](Save-ListsChange -SelectKey $name -ListBox $Lists_Companies -Vars @{ form = $form; orig = $orig } -Change {
        param($work, $v)
        $ob = Get-ITCoreOnboardingSection -Config $work
        $item = New-ITCoreListItem -List companies -Form $v.form -OnboardingEnabled ($ob.enabled -eq $true)
        [void](Set-ITCoreListItem -Config $work -List companies -OriginalKey $v.orig -Item $item)
    })
})
$Lists_Company_Delete_btn.Add_Click({
    $key = $Global:ListsOriginal.companies
    if (-not $key) { return }
    if (-not (Confirm-ListsDelete 'companies' $key)) { return }
    [void](Save-ListsChange -Vars @{ key = $key } -Change { param($work, $v) [void](Remove-ITCoreListItem -Config $work -List companies -Key $v.key) })
})
# --- countries
$Lists_Countries.add_SelectionChanged({
    $key = [string]$Lists_Countries.SelectedItem
    if (-not $key) { return }
    $item = Find-ListsItem 'countries' $key
    if ($null -eq $item) { return }
    $Global:ListsOriginal.countries = [string]$item.name
    $Lists_Country_Name.Text = [string]$item.name
    $Lists_Country_Code.Text = [string]$item.code
    $Lists_Country_Prefix.Text = [string]$item.officePrefix
    $Lists_Country_Group.Text = [string]$item.groupName
    $Lists_Country_State.Text = [string]$item.fixedState
    $Lists_Country_Address.IsChecked = ($item.addressFields -ne $false)
    $Lists_Country_Companies.SelectedItems.Clear()
    foreach ($c in @($item.companies)) { if ($Lists_Country_Companies.Items.Contains([string]$c)) { [void]$Lists_Country_Companies.SelectedItems.Add([string]$c) } }
})
$Lists_Country_New_btn.Add_Click({ Reset-ListsForms; $Lists_Country_Name.Focus() })
$Lists_Country_Save_btn.Add_Click({
    $form = [pscustomobject]@{
        name = $Lists_Country_Name.Text; code = $Lists_Country_Code.Text; officePrefix = $Lists_Country_Prefix.Text; groupName = $Lists_Country_Group.Text
        fixedState = $Lists_Country_State.Text; addressFields = ($Lists_Country_Address.IsChecked -eq $true); companies = @($Lists_Country_Companies.SelectedItems | ForEach-Object { [string]$_ })
    }
    $orig = $Global:ListsOriginal.countries
    $name = $Lists_Country_Name.Text.Trim()
    [void](Save-ListsChange -SelectKey $name -ListBox $Lists_Countries -Vars @{ form = $form; orig = $orig } -Change {
        param($work, $v)
        $ob = Get-ITCoreOnboardingSection -Config $work
        $item = New-ITCoreListItem -List countries -Form $v.form -OnboardingEnabled ($ob.enabled -eq $true)
        [void](Set-ITCoreListItem -Config $work -List countries -OriginalKey $v.orig -Item $item)
    })
})
$Lists_Country_Delete_btn.Add_Click({
    $key = $Global:ListsOriginal.countries
    if (-not $key) { return }
    if (-not (Confirm-ListsDelete 'countries' $key)) { return }
    [void](Save-ListsChange -Vars @{ key = $key } -Change { param($work, $v) [void](Remove-ITCoreListItem -Config $work -List countries -Key $v.key) })
})
# --- departments, with their managers and job titles
function Add-ListsText($ListBox, $TextBox)
{
    $text = $TextBox.Text.Trim()
    if (-not $text) { return }
    foreach ($i in $ListBox.Items) { if ([string]$i -ieq $text) { $TextBox.Text = ""; return } }
    [void]$ListBox.Items.Add($text)
    $TextBox.Text = ""
}
function Remove-ListsSelected($ListBox)
{
    if ($ListBox.SelectedIndex -ge 0) { $ListBox.Items.RemoveAt($ListBox.SelectedIndex) }
}
$Lists_Manager_Add_btn.Add_Click({ Add-ListsText $Lists_Managers $Lists_Manager_Text })
$Lists_Manager_Remove_btn.Add_Click({ Remove-ListsSelected $Lists_Managers })
$Lists_Title_Add_btn.Add_Click({ Add-ListsText $Lists_Titles $Lists_Title_Text })
$Lists_Title_Remove_btn.Add_Click({ Remove-ListsSelected $Lists_Titles })
$Lists_Manager_Text.Add_KeyDown({ param($s, $e) if ($e.Key -eq [System.Windows.Input.Key]::Return) { $e.Handled = $true; Add-ListsText $Lists_Managers $Lists_Manager_Text } })
$Lists_Title_Text.Add_KeyDown({ param($s, $e) if ($e.Key -eq [System.Windows.Input.Key]::Return) { $e.Handled = $true; Add-ListsText $Lists_Titles $Lists_Title_Text } })
$Lists_Departments.add_SelectionChanged({
    $key = [string]$Lists_Departments.SelectedItem
    if (-not $key) { return }
    $item = Find-ListsItem 'departments' $key
    if ($null -eq $item) { return }
    $Global:ListsOriginal.departments = [string]$item.code
    $Lists_Department_Code.Text = [string]$item.code
    $Lists_Managers.Items.Clear(); $Lists_Titles.Items.Clear()
    foreach ($m in @($item.managers)) { [void]$Lists_Managers.Items.Add([string]$m) }
    foreach ($t in @($item.titles)) { [void]$Lists_Titles.Items.Add([string]$t) }
})
$Lists_Department_New_btn.Add_Click({ Reset-ListsForms; $Lists_Department_Code.Focus() })
$Lists_Department_Save_btn.Add_Click({
    # text still typed in the "add" boxes counts as added
    Add-ListsText $Lists_Managers $Lists_Manager_Text
    Add-ListsText $Lists_Titles $Lists_Title_Text
    $form = [pscustomobject]@{ code = $Lists_Department_Code.Text; managers = @($Lists_Managers.Items | ForEach-Object { [string]$_ }); titles = @($Lists_Titles.Items | ForEach-Object { [string]$_ }) }
    $orig = $Global:ListsOriginal.departments
    $code = $Lists_Department_Code.Text.Trim()
    [void](Save-ListsChange -SelectKey $code -ListBox $Lists_Departments -Vars @{ form = $form; orig = $orig } -Change {
        param($work, $v)
        $ob = Get-ITCoreOnboardingSection -Config $work
        $item = New-ITCoreListItem -List departments -Form $v.form -OnboardingEnabled ($ob.enabled -eq $true)
        [void](Set-ITCoreListItem -Config $work -List departments -OriginalKey $v.orig -Item $item)
    })
})
$Lists_Department_Delete_btn.Add_Click({
    $key = $Global:ListsOriginal.departments
    if (-not $key) { return }
    if (-not (Confirm-ListsDelete 'departments' $key)) { return }
    [void](Save-ListsChange -Vars @{ key = $key } -Change { param($work, $v) [void](Remove-ITCoreListItem -Config $work -List departments -Key $v.key) })
})
# --- e-mail formats
function Get-ListsMailPattern
{
    if ($Lists_Mail_Pattern.SelectedItem) { return [string]$Lists_Mail_Pattern.SelectedItem }
    return $Lists_Mail_Pattern.Text.Trim()
}
function Update-ListsMailPreview
{
    $pattern = Get-ListsMailPattern
    if (-not $pattern) { $Lists_Mail_Preview.Text = ""; return }
    $problem = Test-ITCoreNamePattern -Pattern (Resolve-ITCoreNamePattern $pattern)
    if ($problem) { $Lists_Mail_Preview.Text = (T ([string]$problem)); return }
    $tokens = Get-ITCoreNameTokens -Person (Split-ITCorePersonName -FullName 'Jane Doe')
    $local = Expand-ITCoreNamePattern -Pattern (Resolve-ITCoreNamePattern $pattern) -Tokens $tokens
    $Lists_Mail_Preview.Text = (T "Example for Jane Doe:") + " " + $local + "@" + $Global:Config.domain.emailDomain
}
$Lists_Mail_Pattern.add_SelectionChanged({ Update-ListsMailPreview })
$Lists_Mail_Pattern.Add_KeyUp({ Update-ListsMailPreview })
function Add-ListsMailFormat($ListBox)
{
    $pattern = Get-ListsMailPattern
    if (-not $pattern) { return }
    $problem = Test-ITCoreNamePattern -Pattern (Resolve-ITCoreNamePattern $pattern)
    if ($problem) { Show-ListsError ([string]$problem); return }
    foreach ($lb in $Lists_Mail_Options, $Lists_Mail_Fallbacks) { foreach ($i in $lb.Items) { if ([string]$i -ieq $pattern) { Show-ListsError "That format is already in a list."; return } } }
    [void]$ListBox.Items.Add($pattern)
}
$Lists_Mail_AddOption_btn.Add_Click({ Add-ListsMailFormat $Lists_Mail_Options })
$Lists_Mail_AddFallback_btn.Add_Click({ Add-ListsMailFormat $Lists_Mail_Fallbacks })
$Lists_Mail_Remove1_btn.Add_Click({ Remove-ListsSelected $Lists_Mail_Options })
$Lists_Mail_Remove2_btn.Add_Click({ Remove-ListsSelected $Lists_Mail_Fallbacks })
function Move-ListsSelected($ListBox, [int]$Delta)
{
    $i = $ListBox.SelectedIndex
    $j = $i + $Delta
    if ($i -lt 0 -or $j -lt 0 -or $j -ge $ListBox.Items.Count) { return }
    $item = $ListBox.Items[$i]
    $ListBox.Items.RemoveAt($i)
    $ListBox.Items.Insert($j, $item)
    $ListBox.SelectedIndex = $j
}
$Lists_Mail_Up_btn.Add_Click({ Move-ListsSelected $Lists_Mail_Options -1 })
$Lists_Mail_Down_btn.Add_Click({ Move-ListsSelected $Lists_Mail_Options 1 })
$Lists_Mail_Save_btn.Add_Click({
    $opts = [string[]]@($Lists_Mail_Options.Items | ForEach-Object { [string]$_ })
    $fall = [string[]]@($Lists_Mail_Fallbacks.Items | ForEach-Object { [string]$_ })
    $three = [string]$Lists_Mail_ThreeWords.SelectedItem.Uid
    [void](Save-ListsChange -Vars @{ opts = $opts; fall = $fall; three = $three } -Change { param($work, $v) [void](Set-ITCoreNamingLists -Config $work -Options $v.opts -Fallbacks $v.fall -ThreeWordNames $v.three) })
})
# opening the tab loads the current file
$MainTabs.Add_SelectionChanged({
    param($sender, $e)
    if (($e.OriginalSource -eq $MainTabs) -and ($MainTabs.SelectedItem -eq $Lists_Tab)) { Load-ListsEditor }
})

# Enter in a lookup box does the same as its Search button
function Add-EnterToClick($box, $button)
{
    $box.Add_KeyDown({
        param($sender, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::Return)
            {
                $e.Handled = $true
                $button.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
            }
    }.GetNewClosure())
}
Add-EnterToClick $User_TxtBox $Check_User_btn
Add-EnterToClick $Computer_TxtBox $Check_Computer_btn
Add-EnterToClick $Offboarding_TxtBox $Check_Offboarding_btn
Add-EnterToClick $Office_TxtBox $Check_Office_btn
# Screen readers: link each input to its label
[void](Set-ITCoreAccessibleNames -Root $Main_Window)
[void](Set-ITCoreAccessibleNames -Root $Login_Window)
Update-OnboardingHint
# Start the application message loop (smoke scenarios supply their own window lifecycle).
if ($Global:ITCoreDemo) {
    try { [void]$Main_Window.ShowDialog() }
    finally { $Main_Tool_Icon.Dispose() }
    return
}
# Make PowerShell Disappear
$windowcode = '[DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr hWnd, int nCmdShow);'
$asyncwindow = Add-Type -MemberDefinition $windowcode -name Win32ShowWindowAsync -namespace Win32Functions -PassThru
$null = $asyncwindow::ShowWindowAsync((Get-Process -PID $pid).MainWindowHandle, 0)

# Force garbage collection just to start slightly lower RAM usage.
[System.GC]::Collect()

# Create an application context for it to all run within.
# This helps with responsiveness, especially when clicking Exit.
$appContext = New-Object System.Windows.Forms.ApplicationContext
[void][System.Windows.Forms.Application]::Run($appContext)
