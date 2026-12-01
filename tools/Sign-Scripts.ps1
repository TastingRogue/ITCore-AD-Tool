<#
.SYNOPSIS
Signs every .ps1 / .psm1 file in a folder with an Authenticode code-signing certificate.

.DESCRIPTION
Use this on a package folder (not on your git working tree), so signatures do not end up in commits.
With a signed package, machines can use the AllSigned or RemoteSigned execution policy instead of Bypass.
Pass a certificate from your organization's PKI (recommended) with -Thumbprint, or a .pfx with -PfxPath.
Use -CreateTestCertificate only for labs: it makes a self-signed certificate that other computers will not trust.

.EXAMPLE
.\tools\Sign-Scripts.ps1 -Path C:\Temp\ITCore-2.2.0 -Thumbprint 0123ABCD... -TimestampServer http://timestamp.digicert.com

.EXAMPLE
.\tools\Sign-Scripts.ps1 -Path C:\Temp\ITCore-2.2.0 -Verify
#>
[CmdletBinding(DefaultParameterSetName = 'Sign')]
param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(ParameterSetName = 'Sign')][string]$Thumbprint,
    [Parameter(ParameterSetName = 'Sign')][string]$PfxPath,
    [Parameter(ParameterSetName = 'Sign')][securestring]$PfxPassword,
    [Parameter(ParameterSetName = 'Sign')][switch]$CreateTestCertificate,
    [Parameter(ParameterSetName = 'Sign')][string]$TimestampServer,
    [Parameter(ParameterSetName = 'Verify')][switch]$Verify
)

$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $Path -PathType Container)) { throw "Folder not found: $Path" }
$files = Get-ChildItem -LiteralPath $Path -Recurse -File | Where-Object { $_.Extension -in '.ps1', '.psm1' }
if (-not $files) { throw "No .ps1 or .psm1 files under $Path" }

if ($Verify) {
    $rows = foreach ($f in $files) {
        $s = Get-AuthenticodeSignature -LiteralPath $f.FullName
        [pscustomobject]@{ File = $f.FullName.Substring($Path.TrimEnd('\').Length + 1); Status = $s.Status; Signer = $s.SignerCertificate.Subject }
    }
    $rows
    if ($rows | Where-Object { $_.Status -eq 'NotSigned' -or $_.Status -eq 'HashMismatch' }) { throw 'Some files are not signed or were modified after signing.' }
    return
}

$cert = $null
if ($PfxPath) { $cert = Get-PfxCertificate -FilePath $PfxPath -Password $PfxPassword }
elseif ($Thumbprint) { $cert = Get-ChildItem Cert:\CurrentUser\My, Cert:\LocalMachine\My -ErrorAction SilentlyContinue | Where-Object { $_.Thumbprint -eq $Thumbprint } | Select-Object -First 1 }
elseif ($CreateTestCertificate) {
    $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=ITCore Test Signing' -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddYears(1)
    Write-Warning "Self-signed test certificate created: $($cert.Thumbprint). Other computers will not trust it. Remove it with: Remove-Item Cert:\CurrentUser\My\$($cert.Thumbprint)"
}
if (-not $cert) { throw 'Provide -Thumbprint, -PfxPath or -CreateTestCertificate.' }
if (-not ($cert.EnhancedKeyUsageList | Where-Object { $_.ObjectId -eq '1.3.6.1.5.5.7.3.3' })) { throw 'That certificate is not a code-signing certificate.' }
if ($cert.NotAfter -lt (Get-Date)) { throw "The certificate expired on $($cert.NotAfter)." }

$params = @{ Certificate = $cert }
if ($TimestampServer) { $params.TimestampServer = $TimestampServer }
$results = foreach ($f in $files) {
    $r = Set-AuthenticodeSignature -LiteralPath $f.FullName @params
    [pscustomobject]@{ File = $f.FullName.Substring($Path.TrimEnd('\').Length + 1); Status = $r.Status }
}
$results
$bad = @($results | Where-Object { $_.Status -notin 'Valid', 'UnknownError' })
# A self-signed certificate reports UnknownError/UntrustedRoot on machines that do not trust it; the signature is still written.
if ($bad.Count -gt 0 -and -not $CreateTestCertificate) { throw "$($bad.Count) file(s) could not be signed." }
