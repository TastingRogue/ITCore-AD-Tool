<#
.SYNOPSIS
Lists every text the user can see (XAML and dialog messages) as translation keys.

.DESCRIPTION
Dialog messages that contain variables become keys with numbered markers: "Account $User has been deleted"
turns into "Account {0} has been deleted". A translation keeps the same markers, in any order:
  "Account {0} has been deleted": "La cuenta {0} fue eliminada"
Run this tool after changing texts, and add the new keys to resources\lang\<code>.json.
With -Check <code> it lists keys that the language file does not have, and keys it has but the program no longer uses.

.EXAMPLE
.\tools\Extract-Strings.ps1 -Check es
#>
param([string]$Check, [string]$OutFile)
$root = Split-Path $PSScriptRoot -Parent
$keys = New-Object System.Collections.Generic.SortedSet[string]

function Add-Key([string]$s) {
    if ([string]::IsNullOrWhiteSpace($s)) { return }
    $s = $s.Trim()
    if ($s -notmatch '[A-Za-z]{2}') { return }
    [void]$keys.Add($s)
}

foreach ($f in 'MainWindow', 'Login', 'About') {
    $x = New-Object Xml.XmlDocument
    $x.LoadXml(([IO.File]::ReadAllText((Join-Path $root "resources\$f.xaml"), [Text.Encoding]::UTF8)).Replace('{{ROOT}}', 'x').Replace('{{THEME}}', 'Light'))
    foreach ($n in $x.SelectNodes('//*')) {
        foreach ($a in $n.Attributes) {
            if ($a.LocalName -in 'Header', 'Content', 'Text', 'ToolTip', 'ToolTipService.ToolTip', 'Tag' -and $a.Value -notmatch '^\{') { Add-Key $a.Value }
        }
    }
}

$src = [IO.File]::ReadAllText((Join-Path $root 'ITCore.ps1'))
$literal = '"((?:[^"`]|`.)*)"'
$calls = [regex]::Matches($src, "(?:ShowMessageAsync|ShowModalMessageExternal|ShowTypedConfirmation)\(\`$Main_Window,\s*$literal,\s*$literal")
foreach ($m in $calls) {
    foreach ($g in 1, 2) {
        $t = $m.Groups[$g].Value
        $t = $t -replace '`n', "`n" -replace '`"', '"' -replace '``', '`'
        $i = 0
        $t = [regex]::Replace($t, '\$\([^)]*\)|\$\{?[A-Za-z_]\w*(?:\.\w+)*\}?', { param($mm) $script:__n = $script:__n; '{' + ($script:i++) + '}' }.GetNewClosure())
        Add-Key $t
    }
}
# Texts wrapped with (T "...") in the script, with variables turned into markers
foreach ($m in [regex]::Matches($src, '\(T "((?:[^"`]|`.)*)"\)')) {
    $t = $m.Groups[1].Value -replace '`n', "`n" -replace '`"', '"'
    $i = 0
    $t = [regex]::Replace($t, '\$\([^)]*\)|\$\{?[A-Za-z_]\w*(?:\.\w+)*\}?', { param($mm) '{' + ($script:i++) + '}' })
    Add-Key $t
}
# Texts built inside modules (results, details, summaries, report columns). Keep this list in step with the code.
$moduleTexts = @(
    # offboarding steps and results (src\AD\Offboarding.ps1, ITCore.ps1)
    'Disable the AD account, move it and remove group memberships', 'Disable the computers managed by the user',
    'Remove the user from the firewall(s)', 'Lock the Redmine account', 'Remove Microsoft 365 licenses', 'Deactivate the Slack account',
    'Run the {0} steps', 'Disabled, moved to the disabled OU, groups removed', 'No computer is managed by this user', 'No Redmine account found',
    'The user has no licenses', 'Robot started; check Slack to confirm',
    'Offboarding of {0} finished.', 'Steps:', 'These changes are applied now.', 'Dry-run is ON: nothing will be changed.',
    'Apply {0} action(s)?', 'This changes Active Directory.',
    # onboarding summary (ITCore.ps1)
    'Create this account?', 'Name: {0}', 'User: {0}   Mail: {1}', 'Department: {0}   Title: {1}', 'Company: {0}   Office: {1}',
    'Manager: {0}', 'OU: {0}', 'Group: {0}', 'The user must change the password at first sign-in.',
    # report and bulk columns (property names shown as column headers)
    'Account', 'Name', 'Department', 'Mail', 'LastLogon', 'DaysInactive', 'Expires', 'DaysLeft', 'Row', 'Action', 'Identity', 'Status', 'Reason', 'Result',
    'FullName', 'OU', 'Finished: {0} done, {1} with warnings, {2} failed. See the Result column and the log.',
    'Convert Exchange Online mailbox to shared and apply the configured internal reply', 'Licenses were retained because mailbox preservation was selected.',
    # reports (src\Reports\Reports.ps1 catalog and ITCore.ps1 report handlers)
    'Enabled users who have not signed in for the given number of days. The last logon date is replicated about every 14 days, so treat it as approximate.',
    'Enabled users whose password expires within the given number of days. Passwords that already expired appear with a negative number of days left.',
    'Users that are locked out right now.',
    'Enabled computer accounts that have not signed in to the domain for the given number of days. Good candidates to disable or delete.',
    'Enabled users whose password is set to never expire. This is normal for service accounts and a risk for people.',
    'Users created in the last days. Use it to check that every new account was requested.',
    'Disabled users that are still in the employees OU. Offboarding normally moves them to the disabled OU.',
    'Members, including nested ones, of the groups listed in access.protectedGroups. Review who has administrative rights.',
    'Inactive for (days)', 'Expiring within (days)', 'Created in the last (days)',
    'Account management events from configured domain controllers. Requires access to their security logs.', 'Activity in the last (days)',
    'Controller', 'EventId', 'Actor', 'AccountDomain', 'RecordId',
    'Recoverable users and computers from the Active Directory Recycle Bin.', 'OriginalParent', 'ObjectGuid',
    ('Can not change the password.' + "`n`n" + 'Check your rights or go to the admin part.'),
    ('Can not unlock the account {0}.' + "`n`n" + 'Check your rights or go to the admin part.'),
    'No row matches the filter.', '{0} of {1} result(s)', 'Enter a number of days between 1 and {0}.',
    'OperatingSystem', 'PasswordLastSet', 'Created', 'Changed', 'Group', 'Type', '(group not found)',    'Type the account name to confirm:',
    # activity log (src\Core\LogViewer.ps1 columns, ITCore.ps1)
    'Time', 'Level', 'Admin', 'Message', 'Entries shown: {0}', 'Showing the latest 5000 entries',
    # onboarding lists editor (src\Core\ListsEditor.ps1 messages and ITCore.ps1)
    'The name is required.', 'The office (or tick Remote) is required.', 'The code is required.', 'The office prefix is required.', 'The group name is required.',
    'The code uses 1 to 5 letters or digits, for example US.', 'Add at least one manager.', 'Add at least one job title.',
    '''{0}'' already exists.', '''{0}'' no longer exists. Reload the list.', 'The company ''{0}'' does not exist.', 'Choose at least one e-mail format.',
    'Do you want to delete {0} ?', 'It will also be removed from these countries: {0}', 'That format is already in a list.',
    'Never',
    'Limited to {0} rows',
    # misc
    'Confirm', 'Cancel', 'OK', 'Version', 'Release date', 'Author', 'A new version is available',
    '[DRY RUN - no changes are made]', '[READ-ONLY]', '{0} row(s): {1} ready, {2} with problems.', '{0} result(s)', 
    'Sign-in name: {0}',
    'user name in use by {0}',
    'e-mail in use by {0}',
    '{0} address(es) available. Choose one and press the button to create the account.',
    'Type the full name of the employee.',
    'The name has characters that are not allowed. Use letters, spaces, apostrophes, hyphens and, at most, one comma.',
    'Use one comma to separate the given names from the surnames: "Maria Jose, de la Cruz Lopez".',
    'Type at least a given name and a surname.',
    'More than four names: use a comma to separate the given names from the surnames: "Maria Jose, de la Cruz Lopez".',
    'Too many names. Up to three given names and three surnames are supported.',
    'The name has no letters that can be used in an account name. Use letters from the Latin alphabet.',
    'No free account name could be found for ''{0}''.',
    '{0} result(s) - {1}', '{0} result(s).', 'No results.', 'The search failed.', 'Searching...', 'Type', 'Detail'
)
foreach ($extra in $moduleTexts) { Add-Key $extra }
foreach ($extra in 'Confirm', 'Cancel', 'OK') { Add-Key $extra }

if ($Check) {
    $file = Join-Path $root "resources\lang\$Check.json"
    $lang = Get-Content $file -Raw -Encoding UTF8 | ConvertFrom-Json
    $have = @($lang.strings.PSObject.Properties.Name)
    $missing = @($keys | Where-Object { $have -notcontains $_ })
    $unused = @($have | Where-Object { -not $keys.Contains($_) })
    "Missing in ${Check}.json:"; $missing | ForEach-Object { "  $_" }
    "Unused in ${Check}.json:";  $unused | ForEach-Object { "  $_" }
    # a non-zero exit code lets scripts and the CI workflow fail on a missing or leftover translation
    if ($missing.Count -gt 0 -or $unused.Count -gt 0) { exit 1 }    return
}
$o = [ordered]@{}; foreach ($k in $keys) { $o[$k] = '' }
$json = $o | ConvertTo-Json
if ($OutFile) { [IO.File]::WriteAllText($OutFile, $json, (New-Object Text.UTF8Encoding($false))); "wrote $($keys.Count) keys to $OutFile" } else { $keys }
