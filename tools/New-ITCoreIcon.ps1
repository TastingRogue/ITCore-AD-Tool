<#
.SYNOPSIS
Generates resources\itcore.ico and resources\itcore.png from resources\Logo.xaml.
Run again after changing the logo.
#>
$root = Split-Path $PSScriptRoot -Parent
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
$dict = [Windows.Markup.XamlReader]::Load([Xml.XmlReader]::Create("$root\resources\Logo.xaml"))
$drawing = $dict['Logo.Mark']

function Render-Png([int]$size) {
    $img = New-Object System.Windows.Controls.Image
    $img.Source = $drawing; $img.Width = $size; $img.Height = $size
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'HighQuality')
    $img.Measure((New-Object System.Windows.Size $size, $size)); $img.Arrange((New-Object System.Windows.Rect 0, 0, $size, $size)); $img.UpdateLayout()
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($size, $size, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($img)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $ms = New-Object IO.MemoryStream; $enc.Save($ms); return ,$ms.ToArray()
}

$sizes = 16, 24, 32, 48, 64, 128, 256
$pngs = @{}; foreach ($s in $sizes) { $pngs[$s] = Render-Png $s }
[IO.File]::WriteAllBytes("$root\resources\itcore.png", $pngs[256])

# ICO container with PNG-compressed images (Windows Vista and later)
$ms = New-Object IO.MemoryStream; $bw = New-Object IO.BinaryWriter($ms)
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
foreach ($s in $sizes) {
    $dim = if ($s -ge 256) { 0 } else { $s }
    $bw.Write([byte]$dim); $bw.Write([byte]$dim); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$pngs[$s].Length); $bw.Write([uint32]$offset)
    $offset += $pngs[$s].Length
}
foreach ($s in $sizes) { $bw.Write($pngs[$s]) }
$bw.Flush(); [IO.File]::WriteAllBytes("$root\resources\itcore.ico", $ms.ToArray())
"generated: itcore.ico ($((Get-Item "$root\resources\itcore.ico").Length) bytes), itcore.png"
