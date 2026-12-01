# ITCore - language selection and loading. Language files live in resources\lang\<code>.json:
#   { "name": "Espanol", "strings": { "English text": "Translated text", "Account {0} deleted": "Cuenta {0} eliminada" } }
# Configuration: organization.language = "auto" (follow Windows), "en", "es", or any other file you add.

function Get-ITCoreAvailableLanguages {
    $dir = Join-Path $Global:ITCoreRoot 'resources\lang'
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    @(Get-ChildItem -LiteralPath $dir -Filter '*.json' | ForEach-Object { $_.BaseName })
}

function Resolve-ITCoreLanguage {
    <#
    .SYNOPSIS
    Turns the configured value into a language code that has a file ('en' means "no translation").
    #>
    param([string]$Setting = 'auto', [string]$Culture = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName)
    $code = if ([string]::IsNullOrWhiteSpace($Setting) -or $Setting -eq 'auto') { $Culture } else { $Setting }
    $code = $code.ToLowerInvariant()
    if ($code -eq 'en') { return 'en' }
    if ($code -notmatch '^[a-z]{2,3}$') { return 'en' }
    if ((Get-ITCoreAvailableLanguages) -contains $code) { return $code }
    return 'en'
}

function Initialize-ITCoreLanguage {
    <#
    .SYNOPSIS
    Loads the language into the translator. Returns the code that is active ('en' when nothing is translated).
    #>
    param([string]$Setting = 'auto', [string]$Culture = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName)
    $code = Resolve-ITCoreLanguage -Setting $Setting -Culture $Culture
    if ($code -eq 'en') { [ITCore.UI.Translator]::Clear(); $Global:ITCoreLanguage = 'en'; return 'en' }
    $file = Join-Path $Global:ITCoreRoot "resources\lang\$code.json"
    try {
        $json = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8) | ConvertFrom-Json
        $dict = New-Object 'System.Collections.Generic.Dictionary[string,string]'
        foreach ($p in $json.strings.PSObject.Properties) { $dict[$p.Name] = [string]$p.Value }
        [ITCore.UI.Translator]::Load($dict)
        $Global:ITCoreLanguage = $code
        return $code
    }
    catch {
        Write-ITCoreLog -Level WARN -Message "Language '$code' could not be loaded: $($_.Exception.Message)"
        [ITCore.UI.Translator]::Clear(); $Global:ITCoreLanguage = 'en'
        return 'en'
    }
}

# Short helper for texts built in the script: (T "Password for $user has expired")
function T { param([string]$Text) return [ITCore.UI.Translator]::T($Text) }

function Convert-ITCoreWindow {
    param([Parameter(Mandatory)]$Window)
    [ITCore.UI.Translator]::TranslateTree($Window)
}
