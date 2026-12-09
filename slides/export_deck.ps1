$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$pptx = Join-Path $root "slides\Component_A_B_C_Defense.pptx"
$pdf  = Join-Path $root "slides\Component_A_B_C_Defense.pdf"
$tmp  = Join-Path $env:TEMP "deck_slides"
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
$app = New-Object -ComObject PowerPoint.Application
try {
    $pres = $app.Presentations.Open($pptx, $true, $false, $false)
    $pres.SaveAs($pdf, 32)
    foreach ($n in @(2,13,14,15)) {
        $pres.Slides.Item($n).Export((Join-Path $tmp ("slide{0}.png" -f $n)), "PNG", 1600, 900)
    }
    $pages = $pres.Slides.Count
    $pres.Close()
    Write-Host "wrote $pdf ($pages slides); PNGs in $tmp"
}
finally {
    $app.Quit()
    [System.Runtime.InteropServices.Marshal]::ReleaseComObject($app) | Out-Null
}
