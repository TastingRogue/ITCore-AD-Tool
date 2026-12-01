# ITCore - run slow work (Active Directory queries) outside the window thread so the UI keeps responding.
#
#   Start-ITCoreBackground -Script { param($Days) Get-ITCoreInactiveUsers -Days $Days } -ArgumentList 90 `
#       -OnSuccess { param($result) ... update the window ... } -OnError { param($message) ... }
#
# The script runs in its own runspace with the ITCore modules loaded and the same configuration, role,
# dry-run flag and stored credential. Results come back as live objects (same process, no serialization).
# OnSuccess/OnError run on the window thread, so they can touch controls. Only one job per $Key runs at a time.

$Global:ITCoreBackgroundFiles = @()   # module files (relative to the tool folder) to load in the runspace
$script:ITCoreJobs = New-Object System.Collections.ArrayList

function Get-ITCoreBackgroundJobCount { return $script:ITCoreJobs.Count }

function Test-ITCoreBackgroundBusy {
    param([string]$Key)
    foreach ($j in $script:ITCoreJobs) { if ($j.Key -eq $Key) { return $true } }
    return $false
}

function Start-ITCoreBackground {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][scriptblock]$Script,
        [object[]]$ArgumentList = @(),
        [scriptblock]$OnSuccess,
        [scriptblock]$OnError,
        [string]$Key = '',
        [string]$InitScript = '',
        [switch]$SkipActiveDirectory
    )
    if ($Key -and (Test-ITCoreBackgroundBusy -Key $Key)) { throw "That task is already running." }
    # Test hooks (used by tools\Smoke-Test.ps1): skip the AD module and define fake cmdlets inside the runspace.
    if ($Global:ITCoreBackgroundSkipAd) { $SkipActiveDirectory = [switch]$true }
    if (-not $InitScript -and $Global:ITCoreBackgroundInit) { $InitScript = [string]$Global:ITCoreBackgroundInit }

    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'MTA'
    $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()
    foreach ($v in 'ITCoreRoot', 'Config', 'MailSuffix', 'ITCoreDryRun', 'ITCoreRole', 'File', 'File_User', 'Admin_User_Name', 'ITCoreVersion', 'ITCoreDemo', 'ITCoreDemoDirectory', 'ITCoreDemoLog') {
        $rs.SessionStateProxy.SetVariable($v, (Get-Variable -Name $v -Scope Global -ErrorAction SilentlyContinue).Value)
    }

    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $bootstrap = {
        param($files, $init, $skipAd, $userScript, $userArgs)
        $ErrorActionPreference = 'Stop'
        if ($Global:ITCoreDemo) { . (Join-Path $Global:ITCoreRoot 'src\AD\Demo.ps1') }
        elseif (-not $skipAd) { Import-Module ActiveDirectory -ErrorAction Stop }
        foreach ($f in $files) { . (Join-Path $Global:ITCoreRoot $f) }
        if ($init -and -not $Global:ITCoreDemo) { . ([scriptblock]::Create($init)) }
        if (Get-Command Initialize-ITCoreAdminCredential -ErrorAction SilentlyContinue) { Initialize-ITCoreAdminCredential }
        & ([scriptblock]::Create($userScript)) @userArgs
    }
    [void]$ps.AddScript($bootstrap.ToString()).AddArgument($Global:ITCoreBackgroundFiles).AddArgument($InitScript).AddArgument([bool]$SkipActiveDirectory).AddArgument($Script.ToString()).AddArgument($ArgumentList)

    $job = [pscustomobject]@{ Key = $Key; PowerShell = $ps; Runspace = $rs; Async = $ps.BeginInvoke(); OnSuccess = $OnSuccess; OnError = $OnError; Timer = $null }
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $job.Timer = $timer
    [void]$script:ITCoreJobs.Add($job)

    $timer.Add_Tick({
            param($sender, $e)
            $j = $script:ITCoreJobs | Where-Object { $_.Timer -eq $sender } | Select-Object -First 1
            if ($null -eq $j -or -not $j.Async.IsCompleted) { return }
            $sender.Stop()
            $script:ITCoreJobs.Remove($j)
            $result = $null; $err = $null
            try {
                $result = $j.PowerShell.EndInvoke($j.Async)
                if ($j.PowerShell.Streams.Error.Count -gt 0) { $err = $j.PowerShell.Streams.Error[0].ToString() }
            }
            catch { $err = $_.Exception.Message; if ($_.Exception.InnerException) { $err = $_.Exception.InnerException.Message } }
            finally {
                $j.PowerShell.Dispose()
                $j.Runspace.Dispose()
            }
            if ($err) {
                Write-ITCoreLog -Level ERROR -Message "Background task failed: $err"
                if ($j.OnError) { & $j.OnError $err }
            }
            elseif ($j.OnSuccess) { & $j.OnSuccess @($result) }
        })
    $timer.Start()
}
