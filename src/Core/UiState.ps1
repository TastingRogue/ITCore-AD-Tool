# ITCore - remembers the window size, position and last tab between runs (infos\ui-state.json, per user, never versioned).
function Get-ITCoreUiStatePath { return (Join-Path $Global:ITCoreRoot 'infos\ui-state.json') }
function Read-ITCoreUiState {
    <#
    .SYNOPSIS
    The saved window state, or $null when there is none or the file is damaged. Never throws.
    #>
    try {
        $path = Get-ITCoreUiStatePath
        if (-not (Test-Path -LiteralPath $path)) { return $null }
        $s = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($k in 'Left', 'Top', 'Width', 'Height') {
            if ($null -eq $s.$k -or -not ($s.$k -is [ValueType]) -or [double]::IsNaN([double]$s.$k) -or [double]::IsInfinity([double]$s.$k)) { return $null }
        }
        return $s
    }
    catch { return $null }
}
function Save-ITCoreUiState {
    param(
        [Parameter(Mandatory)][double]$Left, [Parameter(Mandatory)][double]$Top,
        [Parameter(Mandatory)][double]$Width, [Parameter(Mandatory)][double]$Height,
        [ValidateSet('Normal', 'Maximized')][string]$WindowState = 'Normal',
        [string]$Tab = ''
    )
    try {
        $dir = Split-Path (Get-ITCoreUiStatePath) -Parent
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [pscustomobject]@{ Left = $Left; Top = $Top; Width = $Width; Height = $Height; WindowState = $WindowState; Tab = $Tab } |
            ConvertTo-Json | Set-Content -LiteralPath (Get-ITCoreUiStatePath) -Encoding UTF8
    }
    catch { }
}
function Resolve-ITCoreWindowBounds {
    <#
    .SYNOPSIS
    Turns a saved state into bounds that are safe to use now: never smaller than the minimum size, never bigger than the
    screen, and never outside it (a monitor may have been unplugged since the state was saved).
    #>
    param(
        [Parameter(Mandatory)]$State,
        [Parameter(Mandatory)][double]$ScreenLeft, [Parameter(Mandatory)][double]$ScreenTop,
        [Parameter(Mandatory)][double]$ScreenWidth, [Parameter(Mandatory)][double]$ScreenHeight,
        [double]$MinWidth = 900, [double]$MinHeight = 560
    )
    $w = [math]::Min([math]::Max([double]$State.Width, $MinWidth), $ScreenWidth)
    $h = [math]::Min([math]::Max([double]$State.Height, $MinHeight), $ScreenHeight)
    $l = [math]::Min([math]::Max([double]$State.Left, $ScreenLeft), $ScreenLeft + $ScreenWidth - $w)
    $t = [math]::Min([math]::Max([double]$State.Top, $ScreenTop), $ScreenTop + $ScreenHeight - $h)
    [pscustomobject]@{ Left = $l; Top = $t; Width = $w; Height = $h }
}
