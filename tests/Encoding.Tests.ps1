Describe 'Project encoding' {
    It 'has no garbled accents and every non-ASCII script has a BOM' {
        $tool = Join-Path $PSScriptRoot '..\tools\Test-Encoding.ps1'
        $result = & $tool 6>&1 *>&1 | Out-String
        $result | Should -Match 'all text files are valid'
    }
}
