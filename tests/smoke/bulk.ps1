# Preview both CSV formats through the real window and background runner.
$Global:Config = Get-Content -LiteralPath (Join-Path $Global:ITCoreRoot 'config\itcore.config.example.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$Global:Config.onboarding.enabled = $true
$Global:ITCoreRole = 'admin'
$Global:ITCoreBackgroundSkipAd = $true
$Global:ITCoreBackgroundInit = @'
function Get-ADObject { param($Identity, $Filter, $SearchBase, $SearchScope, $ResultSetSize) }
function Get-ADGroup { param($Identity) [pscustomobject]@{ DistinguishedName = $Identity } }
function Get-ADUser { param($Filter, $Properties) }
function New-ADUser { throw 'The preview must not create accounts.' }
'@

function Wait-BulkPreview {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while (Test-ITCoreBackgroundBusy -Key 'bulk') {
        if ($timer.Elapsed.TotalSeconds -gt 10) { throw 'Bulk preview timed out.' }
        $Main_Window.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
        Start-Sleep -Milliseconds 30
    }
    $Main_Window.UpdateLayout()
}

$Main_Window.Left = -10000
$Main_Window.Top = -10000
$Main_Window.Show()
$MainTabs.SelectedItem = $Bulk_Tab
$Main_Window.UpdateLayout()
$csv = Join-Path $env:TEMP ('itcore-bulk-' + [guid]::NewGuid().ToString('N') + '.csv')
try {
    @('FullName,Country,Company,Department,Title', 'Ana Torres,US,Contoso Main Office,IT,IT Support Specialist', 'Bad Entry,XX,Missing,IT,Missing') |
        Set-Content -LiteralPath $csv -Encoding UTF8
    Start-BulkPreview -Path $csv
    Wait-BulkPreview
    if (($Global:BulkPlan.Status -join ',') -ne 'Ready,Invalid' -or -not $Bulk_Apply_btn.IsEnabled -or 'Spec' -in $Bulk_Grid.Columns.Header) {
        throw "Unexpected onboarding preview: $($Bulk_Status.Content)"
    }
    $out += "onboarding: rows=$($Bulk_Grid.Items.Count) account=$($Global:BulkPlan[0].Identity) apply=$($Bulk_Apply_btn.IsEnabled)"

    $Global:ITCoreRole = 'readonly'
    @('Action,Identity', 'UnlockAccount,locked.user') | Set-Content -LiteralPath $csv -Encoding UTF8
    Start-BulkPreview -Path $csv
    Wait-BulkPreview
    if ($Global:BulkPlan[0].Action -ne 'UnlockAccount' -or $Bulk_Apply_btn.IsEnabled) { throw 'Unexpected existing-account preview.' }
    $out += "existing accounts: rows=$($Bulk_Grid.Items.Count) read-only apply=$($Bulk_Apply_btn.IsEnabled)"
}
finally { Remove-Item -LiteralPath $csv -ErrorAction SilentlyContinue }
