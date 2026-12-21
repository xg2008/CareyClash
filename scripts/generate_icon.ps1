param(
    [string]$OutIco = ""
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

if ([string]::IsNullOrWhiteSpace($OutIco)) {
    $root = Split-Path -Parent $PSScriptRoot
    $assets = Join-Path $root "assets"
    if (-not (Test-Path $assets)) { New-Item -ItemType Directory -Path $assets -Force | Out-Null }
    $OutIco = Join-Path $assets "careyclash.ico"
}

function Get-BrushFontFamily {
    $installed = New-Object System.Drawing.Text.InstalledFontCollection
    $names = @{}
    foreach ($ff in $installed.Families) { $names[$ff.Name] = $ff }
    $candidates = @("STXingkai", "Brush Script MT", "FZShuTi", "KaiTi", "Segoe Script", "Georgia")
    foreach ($c in $candidates) {
        if ($names.ContainsKey($c)) { return $names[$c] }
    }
    return [System.Drawing.FontFamily]::GenericSerif
}

$script:BrushFamily = Get-BrushFontFamily

function New-CalligraphyCIconBitmap([int]$size) {
    $bmp = New-Object System.Drawing.Bitmap($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.Clear([System.Drawing.Color]::Transparent)

    # Apple translucent frosted glass squircle tile
    $pad = [float]($size * 0.05)
    $w = [float]($size - $pad * 2.0)
    $r = [float]($w * 0.24)
    $d = [float]($r * 2.0)

    $tilePath = New-Object System.Drawing.Drawing2D.GraphicsPath
    $tilePath.AddArc($pad, $pad, $d, $d, 180, 90)
    $tilePath.AddArc([float]($pad + $w - $d), $pad, $d, $d, 270, 90)
    $tilePath.AddArc([float]($pad + $w - $d), [float]($pad + $w - $d), $d, $d, 0, 90)
    $tilePath.AddArc($pad, [float]($pad + $w - $d), $d, $d, 90, 90)
    $tilePath.CloseFigure()

    # 7-color Apple rainbow gradient squircle background
    $tileRect = New-Object System.Drawing.RectangleF($pad, $pad, $w, $w)
    $tileBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
        $tileRect,
        [System.Drawing.Color]::FromArgb(255, 255, 59, 48),
        [System.Drawing.Color]::FromArgb(255, 175, 82, 222),
        135
    )
    $cb = New-Object System.Drawing.Drawing2D.ColorBlend
    $cb.Colors = @(
        [System.Drawing.Color]::FromArgb(255, 255, 59, 48),   # Red
        [System.Drawing.Color]::FromArgb(255, 255, 149, 0),   # Orange
        [System.Drawing.Color]::FromArgb(255, 255, 204, 0),   # Yellow
        [System.Drawing.Color]::FromArgb(255, 52, 199, 89),   # Green
        [System.Drawing.Color]::FromArgb(255, 0, 199, 190),   # Cyan
        [System.Drawing.Color]::FromArgb(255, 0, 122, 255),   # Blue
        [System.Drawing.Color]::FromArgb(255, 175, 82, 222)   # Purple
    )
    $cb.Positions = @(0.0, 0.166, 0.333, 0.5, 0.666, 0.833, 1.0)
    $tileBrush.InterpolationColors = $cb
    $g.FillPath($tileBrush, $tilePath)
    $rimPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(140, 255, 255, 255), [Math]::Max(1.0, [float]($size * 0.02)))
    $g.DrawPath($rimPen, $tilePath)

    # Calligraphy brush letter "C" path centered inside the tile
    $cPath = New-Object System.Drawing.Drawing2D.GraphicsPath
    $sf = [System.Drawing.StringFormat]::GenericTypographic
    $cPath.AddString("C", $script:BrushFamily, [int][System.Drawing.FontStyle]::Bold, [float]($size * 0.85), (New-Object System.Drawing.PointF(0, 0)), $sf)
    $bounds = $cPath.GetBounds()
    if ($bounds.Width -gt 0 -and $bounds.Height -gt 0) {
        $target = [float]($size * 0.72)
        $scale = [Math]::Min($target / $bounds.Width, $target / $bounds.Height)
        $m = New-Object System.Drawing.Drawing2D.Matrix
        $m.Translate([float](-$bounds.X - $bounds.Width / 2.0), [float](-$bounds.Y - $bounds.Height / 2.0))
        $m.Scale($scale, $scale, [System.Drawing.Drawing2D.MatrixOrder]::Append)
        $m.Translate([float]($size * 0.50), [float]($size * 0.50), [System.Drawing.Drawing2D.MatrixOrder]::Append)
        $cPath.Transform($m)
        $m.Dispose()
    }

    # Soft shadow under pure white calligraphy C for crisp contrast
    $shadowState = $g.Save()
    $g.TranslateTransform([float]($size * 0.018), [float]($size * 0.028))
    $shadowBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(75, 15, 23, 42))
    $g.FillPath($shadowBrush, $cPath)
    $shadowBrush.Dispose()
    $g.Restore($shadowState)

    # Pure white calligraphy "C"
    $whiteBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
    $g.FillPath($whiteBrush, $cPath)
    $whiteBrush.Dispose()

    $cPath.Dispose()
    $tileBrush.Dispose()
    $rimPen.Dispose()
    $tilePath.Dispose()
    $g.Dispose()
    return $bmp
}

$logoPng = Join-Path (Split-Path -Parent $OutIco) "careyclash_logo.png"
$srcLogoBmp = $null
if (Test-Path $logoPng) {
    $srcLogoBmp = [System.Drawing.Image]::FromFile($logoPng)
}

$sizes = @(256, 64, 48, 32, 16)
$pngList = New-Object System.Collections.ArrayList

foreach ($sz in $sizes) {
    if ($null -ne $srcLogoBmp) {
        $bmp = New-Object System.Drawing.Bitmap($sz, $sz, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
        $g.Clear([System.Drawing.Color]::Transparent)
        $g.DrawImage($srcLogoBmp, 0, 0, $sz, $sz)
        $g.Dispose()
    } else {
        $bmp = New-CalligraphyCIconBitmap $sz
    }
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $null = $pngList.Add($ms.ToArray())
    $ms.Dispose()
    $bmp.Dispose()
}
if ($null -ne $srcLogoBmp) { $srcLogoBmp.Dispose() }

$fs = New-Object System.IO.FileStream($OutIco, [System.IO.FileMode]::Create)
$bw = New-Object System.IO.BinaryWriter($fs)

$bw.Write([UInt16]0)
$bw.Write([UInt16]1)
$bw.Write([UInt16]$sizes.Count)

$offset = 6 + ($sizes.Count * 16)
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]
    $data = [byte[]]$pngList[$i]
    $wByte = if ($sz -ge 256) { [byte]0 } else { [byte]$sz }
    $bw.Write($wByte)
    $bw.Write($wByte)
    $bw.Write([byte]0)
    $bw.Write([byte]0)
    $bw.Write([UInt16]1)
    $bw.Write([UInt16]32)
    $bw.Write([UInt32]$data.Length)
    $bw.Write([UInt32]$offset)
    $offset += $data.Length
}

for ($i = 0; $i -lt $sizes.Count; $i++) {
    $bw.Write([byte[]]$pngList[$i])
}

$bw.Flush()
$bw.Close()
$fs.Close()
Write-Host "[OK] Generated Google-color calligraphy C icon: $OutIco" -ForegroundColor Green
