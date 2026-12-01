# ITCore - version and update check. The tool never downloads or runs code by itself:
# it only tells the admin that a newer version is published.

$Global:ITCoreVersion = [version]'2.3.0'
$Global:ITCoreReleaseDate = '2026-11-30'

function Get-ITCoreUpdateInfo {
    <#
    .SYNOPSIS
    Reads the JSON at updates.versionUrl ({"version":"2.3.0","notes":"..."}) from https, a UNC share or a local file.
    Returns $null when not configured or unreachable.
    #>
    $url = [string]$Global:Config.updates.versionUrl
    if ([string]::IsNullOrWhiteSpace($url)) { return $null }
    try {
        if ($url -match '^https://') {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $json = (Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 8).Content
        }
        elseif ($url -match '^(\\\\|[A-Za-z]:\\)') {
            $json = Get-Content -LiteralPath $url -Raw -Encoding UTF8
        }
        else { throw "updates.versionUrl must be an https URL, a UNC path or a local path." }

        $info = $json | ConvertFrom-Json
        $latest = [version]([string]$info.version)
        return [pscustomobject]@{
            Current   = $Global:ITCoreVersion
            Latest    = $latest
            Available = ($latest -gt $Global:ITCoreVersion)
            Notes     = [string]$info.notes
        }
    }
    catch {
        Write-ITCoreLog -Level WARN -Message "Update check failed: $($_.Exception.Message)"
        return $null
    }
}
