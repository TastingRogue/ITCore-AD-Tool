# Exercise the production demo startup and background runspace with no test AD stubs.
$ErrorActionPreference = 'Stop'
if (-not $Global:ITCoreDemo -or -not $Global:ITCoreDryRun -or $Global:Creds -or (Get-Module ActiveDirectory)) {
    throw 'The demo started with production directory access.'
}
if ($Main_Tool_Icon.Visible -or $Office_Tab.Visibility -ne 'Collapsed' -or $Lists_Tab.Visibility -ne 'Collapsed') {
    throw 'Production controls should be unavailable in demo mode.'
}

$Main_Window.Left = -10000
$Main_Window.Top = -10000
$Main_Window.Show()
$Main_Window.UpdateLayout()
if ($Main_Window.Title -notmatch '\[DEMO') { throw 'The demo title is missing.' }

function Wait-DemoWorker([string]$Key) {
    $wait = [Diagnostics.Stopwatch]::StartNew()
    while (Test-ITCoreBackgroundBusy -Key $Key) {
        if ($wait.Elapsed.TotalSeconds -gt 10) { throw "The demo worker timed out: $Key" }
        $Main_Window.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
        Start-Sleep -Milliseconds 30
    }
    $Main_Window.UpdateLayout()
}

$user = Find-ITCoreUser -Text 'maria'
if ($user.Users[0].SamAccountName -ne 'maria.santos') { throw 'The example user could not be found.' }
$computer = Find-ITCoreComputer -Text 'DEMO-PC01'
if ($computer.Status -ne 'Found' -or -not (Test-ITCoreComputerOnline -Name 'DEMO-PC01')) { throw 'The example computer could not be found.' }
foreach ($report in Get-ITCoreReportCatalog) {
    if (-not @(Invoke-ITCoreReport -Id $report.Id -Days $report.Default).Count) { throw "Missing demo data for $($report.Id)." }
}
$offboarding = @(Invoke-ITCoreOffboarding -User @{ Sam = 'sam.rivera' } -Steps @('ad-user', 'computers'))
if (($offboarding.Status -join ',') -ne 'DryRun,DryRun' -or -not (Get-ADUser -Identity 'sam.rivera').Enabled) {
    throw 'The demo did not simulate offboarding.'
}
if (-not @(Get-ITCoreLogEntries -Group 'actions' -Filter 'sam.rivera').Count) { throw 'The simulation is missing from the demo history.' }
$out += 'Demo startup, synthetic search and offboarding simulation passed.'

$MainTabs.SelectedItem = $Report_Tab
$Report_Type.SelectedItem = $Report_Type.Items | Where-Object Uid -eq 'locked-accounts'
$Report_Run_btn.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
Wait-DemoWorker -Key 'report'
if ($Global:ReportData[0].Account -ne 'sam.rivera') { throw 'The demo report did not return the synthetic account.' }

$Report_Type.SelectedItem = $Report_Type.Items | Where-Object Uid -eq 'deleted-accounts'
$Report_Run_btn.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
Wait-DemoWorker -Key 'report'
$Report_Grid.SelectedIndex = 0
if ($Global:ReportData[0].Account -ne 'former.demo' -or -not $Report_Restore_btn.IsEnabled) { throw 'The demo Recycle Bin result could not be selected for recovery.' }

$csv = Join-Path $env:TEMP ('itcore-demo-' + [guid]::NewGuid().ToString('N') + '.csv')
try {
    @('FullName,Country,Company,Department,Title', 'Alex Taylor,US,Demo Support,IT,IT Support Specialist') |
        Set-Content -LiteralPath $csv -Encoding UTF8
    $MainTabs.SelectedItem = $Bulk_Tab
    Start-BulkPreview -Path $csv
    Wait-DemoWorker -Key 'bulk'
    if ($Global:BulkPlan[0].Identity -ne 'alex.taylor' -or $Global:BulkPlan[0].Status -ne 'Ready') {
        throw "Demo bulk preview failed: $($Bulk_Status.Content)"
    }
    $result = Invoke-ITCoreBulk -Plan $Global:BulkPlan
    if ($result.Result -ne 'DryRun (no change)' -or (Get-ADUser -Identity 'alex.taylor')) {
        throw 'Bulk creation must leave the demo directory unchanged.'
    }
    $out += 'Demo background reporting, CSV preview and simulated creation passed.'
}
finally { Remove-Item -LiteralPath $csv -ErrorAction SilentlyContinue }
