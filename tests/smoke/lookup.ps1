# AD Users, AD Computers and Offboarding lookups on the real window, with a fake directory defined here.
$Main_Window.Left = -10000; $Main_Window.Top = -10000; $Main_Window.Show(); $Main_Window.UpdateLayout()
function Pump($ms) { $sw = [Diagnostics.Stopwatch]::StartNew(); while ($sw.ElapsedMilliseconds -lt $ms) { $Main_Window.Dispatcher.Invoke([Action]{}, 'ApplicationIdle'); Start-Sleep -Milliseconds 30 } }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))); Pump 150 }
function New-FakeUser($sam, $enabled = $true, $locked = $false) {
    [pscustomobject]@{ SamAccountName = $sam; Name = "Name $sam"; DistinguishedName = "CN=$sam,OU=E,DC=x"; Enabled = $enabled; LockedOut = $locked; PasswordExpired = $false
        LastLogonDate = (Get-Date).AddDays(-1); Department = 'IT'; Mail = "$sam@x"; PasswordNeverExpires = $true; PasswordLastSet = (Get-Date).AddDays(-60) }
}
$script:Users = @()
$script:Computers = @()
function Get-ADUser { param($Filter, $SearchBase, $Properties, $Identity, $Credential, $ErrorAction)
    if ($Identity) { return [pscustomobject]@{ SamAccountName = [string]$Identity; 'msDS-UserPasswordExpiryTimeComputed' = [int64]::MaxValue } }
    @($script:Users) }
function Get-ADComputer { param($Filter, $SearchBase, $Properties, $Identity, $Credential, $ErrorAction) @($script:Computers) }
function Get-ADPrincipalGroupMembership { param($Identity, $ErrorAction) @([pscustomobject]@{ Name = 'Staff' }, [pscustomobject]@{ Name = 'Admins' }) }
function Label($x) { if ($null -eq $x) { '' } else { [string]$x.Content } }
# found: the account never expires its password (this used to make the whole lookup fail)
$script:Users = @(New-FakeUser 'jane')
$User_TxtBox.Text = 'jane'; Click $Check_User_btn
$out += "user found: account=" + (Label $Account_Value) + " expiry='" + (Label $PWD_Expiration_Date_Value) + "' ok=" + $User_Block_OK.Visibility + " groups=" + (@($DatagGrid_Groups.Items).Count)
# several matches
$script:Users = @(New-FakeUser 'bob1'; New-FakeUser 'bob2')
$User_TxtBox.Text = 'bob'; Click $Check_User_btn
$out += "user multiple: rows=" + @($DatagGrid_Users.Items).Count + " grid=" + $DatagGrid_MultiUsers.Visibility + " warning='" + (Label $Warning_Label) + "'"
# not found
$script:Users = @()
$User_TxtBox.Text = 'nobody'; Click $Check_User_btn
$out += "user not found: warning='" + (Label $Warning_Label) + "' ko=" + $User_Block_KO.Visibility
# locked and disabled
$script:Users = @(New-FakeUser 'locked.guy' $false $true)
$User_TxtBox.Text = 'locked'; Click $Check_User_btn
$out += "user locked+disabled: warning='" + (Label $Warning_Label) + "' unlock enabled=" + $User_Unlock_Account.IsEnabled
# nothing typed
$User_TxtBox.Text = ''; [ITCore.UI.Dialogs]::LastModalMessage = ''; Click $Check_User_btn
$out += "empty: toasts=" + [ITCore.UI.Dialogs]::ActiveToasts.Count
# offboarding
$script:Users = @(New-FakeUser 'leaver')
$Offboarding_TxtBox.Text = 'leaver'; Click $Check_Offboarding_btn
$out += "offboarding found: account=" + (Label $Offboarding_Account_Value) + " expiry='" + (Label $Offboarding_PWD_Expiration_Date_Value) + "'"
$script:Users = @()
$Offboarding_TxtBox.Text = 'ghost'; Click $Check_Offboarding_btn
$out += "offboarding not found: warning='" + (Label $Offboarding_Warning_Label) + "'"
# computers: one, then several, then none
$script:Computers = @([pscustomobject]@{ Name = 'localhost'; DistinguishedName = 'CN=localhost,OU=C,DC=x'; Enabled = $true; LockedOut = $false; PasswordExpired = $false; OperatingSystem = 'Windows 11'; IPv4Address = '127.0.0.1' })
$Computer_TxtBox.Text = 'localhost'; Click $Check_Computer_btn
$out += "computer found: name=" + (Label $Computer_DisplayName_Value) + " ping(before)='" + (Label $Ping_Status) + "'"
Pump 1500
$out += "computer ping(after)='" + (Label $Ping_Status) + "' groups=" + @($Computer_DatagGrid_Groups.Items).Count
$script:Computers = @([pscustomobject]@{ Name = 'PC1'; OperatingSystemVersion = '10'; IPv4Address = '1.1.1.1' }, [pscustomobject]@{ Name = 'PC2'; OperatingSystemVersion = '11'; IPv4Address = '1.1.1.2' })
$Computer_TxtBox.Text = 'PC'; Click $Check_Computer_btn
$out += "computer multiple: rows=" + @($DatagGrid_Computers.Items).Count + " warning='" + (Label $Computer_Warning_Label) + "'"
$script:Computers = @()
$Computer_TxtBox.Text = 'nopc'; Click $Check_Computer_btn
$out += "computer not found: warning='" + (Label $Computer_Warning_Label) + "'"
