param()
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$appRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$sourcePath = Join-Path $appRoot 'assets/branding/app_icon_source.png'
$sourceImage = [System.Drawing.Image]::FromFile($sourcePath)
$written = [System.Collections.Generic.List[string]]::new()

# Deterministic platform-size conversion of the approved artwork, not a build.
function Write-LauncherPng([string]$relativePath, [int]$pixels) {
    $targetPath = [System.IO.Path]::GetFullPath((Join-Path $appRoot $relativePath))
    if (-not $targetPath.StartsWith($appRoot + [System.IO.Path]::DirectorySeparatorChar)) {
        throw 'Icon target must remain inside the mobile project.'
    }
    [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($targetPath)) | Out-Null
    $bitmap = [System.Drawing.Bitmap]::new($pixels, $pixels, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $attributes = [System.Drawing.Imaging.ImageAttributes]::new()
        try {
            $attributes.SetWrapMode([System.Drawing.Drawing2D.WrapMode]::TileFlipXY)
            $rectangle = [System.Drawing.Rectangle]::new(0, 0, $pixels, $pixels)
            $graphics.DrawImage($sourceImage, $rectangle, 0, 0, $sourceImage.Width, $sourceImage.Height,
                [System.Drawing.GraphicsUnit]::Pixel, $attributes)
        } finally { $attributes.Dispose() }
        $bitmap.Save($targetPath, [System.Drawing.Imaging.ImageFormat]::Png)
        $written.Add($relativePath)
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}

try {
    Write-LauncherPng 'assets/branding/app_icon.png' 1024
    Write-LauncherPng 'assets/branding/app_icon_preview.png' 192
    $densities = @{ mdpi = 48; hdpi = 72; xhdpi = 96; xxhdpi = 144; xxxhdpi = 192 }
    foreach ($density in $densities.Keys) {
        Write-LauncherPng "android/app/src/main/res/mipmap-$density/ic_launcher.png" $densities[$density]
    }
    $catalogPath = Join-Path $appRoot 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json'
    $catalog = Get-Content -LiteralPath $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($slot in $catalog.images) {
        if (-not $slot.filename) { continue }
        $points = [double]::Parse(($slot.size -split 'x')[0], [System.Globalization.CultureInfo]::InvariantCulture)
        $scale = [double]::Parse(($slot.scale -replace 'x$', ''), [System.Globalization.CultureInfo]::InvariantCulture)
        Write-LauncherPng "ios/Runner/Assets.xcassets/AppIcon.appiconset/$($slot.filename)" ([int]($points * $scale))
    }
    [pscustomobject]@{ Source = 'assets/branding/app_icon_source.png'; Generated = $written.Count; Files = $written } | ConvertTo-Json -Depth 3
} finally { $sourceImage.Dispose() }
