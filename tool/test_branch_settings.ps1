param([switch]$CapturePreviews, [string]$BrowserTestName = '')
$ErrorActionPreference = 'Stop'
$branchWorkspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$branchRenderer = Join-Path $branchWorkspace 'test/canvaskit'
$branchCreatedRenderer = $false
Push-Location $branchWorkspace
try {
    flutter test --no-pub test/branch_settings_excel_export_test.dart test/branch_setting_choices_test.dart
    if ($LASTEXITCODE -ne 0) { throw 'Branch settings Excel checks failed.' }
    if (Test-Path -LiteralPath $branchRenderer) { throw 'Test renderer directory already exists.' }
    $branchFlutterRoot = Split-Path (Split-Path (Get-Command flutter).Source -Parent) -Parent
    $branchEngineSource = Join-Path $branchFlutterRoot 'bin/cache/flutter_web_sdk/canvaskit/chromium'
    New-Item -ItemType Directory -Path (Join-Path $branchRenderer 'chromium') | Out-Null
    $branchCreatedRenderer = $true
    foreach ($branchEngineFile in @('canvaskit.js', 'canvaskit.wasm')) {
        Copy-Item -LiteralPath (Join-Path $branchEngineSource $branchEngineFile) -Destination (Join-Path $branchRenderer "chromium/$branchEngineFile")
    }
    Copy-Item -LiteralPath (Join-Path $branchFlutterRoot 'bin/cache/artifacts/material_fonts/roboto-regular.ttf') -Destination (Join-Path $branchRenderer 'roboto.ttf')
    Copy-Item -LiteralPath (Join-Path $branchFlutterRoot 'bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf') -Destination (Join-Path $branchRenderer 'material-icons.otf')
    $branchTestArgs = @('test', '--no-pub', '--platform', 'chrome', 'test/branch_setting_performance_web_test.dart', '--reporter', 'expanded')
    if ($BrowserTestName) { $branchTestArgs += @('--name', $BrowserTestName) }
    if ($CapturePreviews) { $branchTestArgs += '--dart-define=CAPTURE_BRANCH_PREVIEW=true' }
    & flutter @branchTestArgs 2>&1 | Tee-Object -FilePath "$env:TEMP/branch-settings-browser-tests.log" | ForEach-Object { if ($_ -notmatch '^BRANCH_(DIALOG_)?PREVIEW_') { $_ } }
    if ($LASTEXITCODE -ne 0) { throw 'Branch Setting browser checks failed.' }
    flutter test --no-pub test/inventory_overview_retention_test.dart
    if ($LASTEXITCODE -ne 0) { throw 'Inventory page retention checks failed.' }
} finally {
    if ($branchCreatedRenderer) {
        foreach ($branchEngineFile in @('canvaskit.js', 'canvaskit.wasm')) {
            $branchCreatedFile = Join-Path $branchRenderer "chromium/$branchEngineFile"
            if (Test-Path -LiteralPath $branchCreatedFile) { Remove-Item -LiteralPath $branchCreatedFile }
        }
        $branchCreatedIcons = Join-Path $branchRenderer 'material-icons.otf'
        if (Test-Path -LiteralPath $branchCreatedIcons) { Remove-Item -LiteralPath $branchCreatedIcons }
        $branchCreatedFont = Join-Path $branchRenderer 'roboto.ttf'
        if (Test-Path -LiteralPath $branchCreatedFont) { Remove-Item -LiteralPath $branchCreatedFont }
        Remove-Item -LiteralPath (Join-Path $branchRenderer 'chromium')
        Remove-Item -LiteralPath $branchRenderer
    }
    Pop-Location
}
