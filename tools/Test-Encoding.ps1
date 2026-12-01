<#
.SYNOPSIS
Checks that every text file of the project is valid UTF-8 and free of "garbled accents" (mojibake).

.DESCRIPTION
What goes wrong with accents, and what this tool looks for:
  1. Garbled text: an accented letter shows up as two or three odd symbols (for example a capital A with a tilde
     followed by a symbol), or as the replacement character. It happens when a UTF-8 file is read as ANSI and
     saved again.
  2. Invalid UTF-8 bytes (a file saved as Windows-1252 / ANSI).
  3. Scripts (.ps1 .psm1) with accents but without a BOM. Windows PowerShell 5.1 reads them as ANSI and garbles
     them. The fix is to save them as "UTF-8 with BOM".
Use -Fix to repair what can be repaired safely: it repairs only the damaged sequences (a file can mix good and
damaged lines), re-encodes scripts that need a BOM, and re-encodes ANSI files when the result is clean.
Anything else is listed for you to review. Without -Fix nothing is changed.
This file contains no accented characters on purpose, so the tool never reports itself.

.EXAMPLE
.\tools\Test-Encoding.ps1          # report
.\tools\Test-Encoding.ps1 -Fix     # repair and report
#>
[CmdletBinding()]
param([switch]$Fix, [string]$Root = (Split-Path $PSScriptRoot -Parent))

$textExtensions = '.ps1', '.psm1', '.psd1', '.cs', '.json', '.xaml', '.md', '.txt', '.xml', '.config', '.csv'
$scriptExtensions = '.ps1', '.psm1', '.psd1'
$skipFolders = '\.git\', '\dist\', '\infos\', '\logs\', '\slackpublish\', '\Assets\', '\node_modules\'

$strict = New-Object System.Text.UTF8Encoding($false, $true)
$bomUtf8 = New-Object System.Text.UTF8Encoding($true)
$plainUtf8 = New-Object System.Text.UTF8Encoding($false)
$cp1252 = [System.Text.Encoding]::GetEncoding(1252)

# UTF-8 text that was read as Windows-1252 shows each UTF-8 byte as one character. "Continuation" bytes (0x80-0xBF)
# appear as these characters in Windows-1252.
$cont = '[\u0080-\u00BF\u0152\u0153\u0160\u0161\u0178\u017D\u017E\u0192\u02C6\u02DC\u2013\u2014\u2018-\u201E\u2020-\u2022\u2026\u2030\u2039\u203A\u20AC\u2122]'
$sequence = [regex]"[\u00C2-\u00DF]$cont|[\u00E0-\u00EF]$cont{2}|[\u00F0-\u00F4]$cont{3}"
$garbled = [regex]"[\u00C2\u00C3]$cont|\u00E2\u20AC|\uFFFD"

function Get-ProjectTextFiles {
    foreach ($f in (Get-ChildItem -LiteralPath $Root -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        $path = $f.FullName
        if ($skipFolders | Where-Object { $path -like "*$_*" }) { continue }
        if ($textExtensions -contains $f.Extension.ToLowerInvariant()) { $f }
    }
}

function Repair-Garbled([string]$Text) {
    # Fix only the damaged sequences. Repeats for text that was damaged twice.
    $current = $Text
    for ($round = 0; $round -lt 3; $round++) {
        $next = $sequence.Replace($current, {
                param($m)
                try { return $strict.GetString($cp1252.GetBytes($m.Value)) } catch { return $m.Value }
            })
        if ($next -eq $current) { break }
        $current = $next
    }
    return $current
}

$problems = New-Object System.Collections.Generic.List[object]

foreach ($file in Get-ProjectTextFiles) {
    $rel = $file.FullName.Substring($Root.Length).TrimStart('\')
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    if ($bytes.Length -eq 0) { continue }
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $skip = if ($hasBom) { 3 } else { 0 }
    $isScript = $scriptExtensions -contains $file.Extension.ToLowerInvariant()

    $text = $null
    try { $text = $strict.GetString($bytes, $skip, $bytes.Length - $skip) }
    catch {
        $entry = [pscustomobject]@{ File = $rel; Problem = 'Not valid UTF-8 (probably saved as ANSI)'; Fixed = $false }
        $problems.Add($entry)
        if ($Fix) {
            $ansi = $cp1252.GetString($bytes)
            if (-not $garbled.IsMatch($ansi)) {
                [IO.File]::WriteAllText($file.FullName, $ansi, $(if ($isScript) { $bomUtf8 } else { $plainUtf8 }))
                $entry.Fixed = $true
            }
        }
        continue
    }

    $dirty = $false
    if ($garbled.IsMatch($text)) {
        $repaired = Repair-Garbled -Text $text
        $clean = ($repaired -ne $text) -and -not $garbled.IsMatch($repaired)
        $problems.Add([pscustomobject]@{ File = $rel; Problem = 'Garbled accents (an accented letter shows as two or three odd symbols)'; Fixed = ($Fix -and $clean) })
        if ($Fix -and $clean) { $text = $repaired; $dirty = $true }
    }

    $nonAscii = [regex]::IsMatch($text, '[^\u0000-\u007F]')
    if ($isScript -and $nonAscii -and -not $hasBom) {
        $problems.Add([pscustomobject]@{ File = $rel; Problem = 'Script with accents but no BOM (Windows PowerShell 5.1 would read it as ANSI)'; Fixed = [bool]$Fix })
        if ($Fix) { $dirty = $true }
    }

    if ($dirty) {
        $encoding = if ($isScript -and ($nonAscii -or $hasBom)) { $bomUtf8 } else { New-Object System.Text.UTF8Encoding($hasBom) }
        [IO.File]::WriteAllText($file.FullName, $text, $encoding)
    }
}

if ($problems.Count -eq 0) { Write-Host 'Encoding: all text files are valid UTF-8 with no garbled accents.' -ForegroundColor Green }
else { Write-Host (($problems | Sort-Object File | Format-Table File, Problem, Fixed -AutoSize -Wrap | Out-String -Width 220)) }
return $problems.ToArray()
