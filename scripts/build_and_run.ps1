param([switch]$BuildOnly,[switch]$PrivateBuild,[string]$OutputDirectory)
$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot
Set-Location $RootDir
$stageDir = if ($OutputDirectory) { $OutputDirectory } else { $RootDir }
$define = if ($PrivateBuild) { "/define:PRIVATE" } else { "/define:PUBLIC" }
Write-Host "CareyClash v1.07"
$fwDir = Join-Path $env:SystemRoot "Microsoft.NET\Framework64\v4.0.30319"
if (-not (Test-Path (Join-Path $fwDir "csc.exe"))) {
    $fwDir = Join-Path $env:SystemRoot "Microsoft.NET\Framework\v4.0.30319"
}
$csc = Join-Path $fwDir "csc.exe"
$wpfDir = Join-Path $fwDir "WPF"

# 1. Generate icon & compile latest binaries without disrupting live running service
Write-Host "[1/4] Generating calligraphy C icon & compiling latest binaries ..." -ForegroundColor Yellow
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $RootDir "scripts\generate_icon.ps1")
$iconFile = Join-Path $RootDir "assets\careyclash.ico"

# Compile CareyClashService.exe into stageDir (never touches running service!)
& $csc /nologo /langversion:5 /codepage:65001 /optimize+ /target:exe /out:"$stageDir\CareyClashService.exe" `
    /r:System.dll /r:System.Core.dll /r:System.ServiceProcess.dll /r:System.Web.Extensions.dll `
    /r:System.Security.dll /r:System.Numerics.dll $define "src\Shared\*.cs" "src\Service\*.cs"
if ($LASTEXITCODE -ne 0) { Write-Host "[ERROR] Failed to compile CareyClashService.exe" -ForegroundColor Red; exit 1 }

& $csc /nologo /langversion:5 /codepage:65001 /optimize+ /target:exe /out:"$stageDir\careyclash-cli.exe" /resource:SKILL.md,careyclash.skill $define /r:System.Web.Extensions.dll /r:System.Core.dll "src\Shared\*.cs" "src\Cli\*.cs"
if ($LASTEXITCODE) { throw "CLI build failed" }
$appArgs = @(
    "/nologo", "/langversion:5", "/codepage:65001", "/optimize+", "/target:winexe", "/out:$stageDir\CareyClash.exe",
    "/r:System.dll", "/r:System.Core.dll", "/r:System.Drawing.dll", "/r:System.Windows.Forms.dll", "/r:System.Web.Extensions.dll",
    "/r:System.Xaml.dll",
    "/r:$wpfDir\PresentationFramework.dll",
    "/r:$wpfDir\PresentationCore.dll",
    "/r:$wpfDir\WindowsBase.dll",
    "/define:$(if ($PrivateBuild) { 'PRIVATE' } else { 'PUBLIC' })", "src\Shared\MobileSync.cs", "src\Shared\WarpConfig.cs", "src\Shared\Agent.cs", "src\Shared\Upgrade.cs", "src\Shared\Models.cs", "src\Shared\I18n.cs", "src\Shared\TrafficStore.cs", "src\Shared\ConfigBuilder.cs",
    "src\App\NetworkPanel.cs", "src\App\QrMatrix.cs", "src\App\AgentSettings.cs", "src\App\CitySkylineControl.cs", "src\App\DeskGlass.cs", "src\App\GlassBlur.cs", "src\App\PanelWindow.cs", "src\App\UiBridge.cs",
    "src\App\CoreClient.cs", "src\App\FeatureWindows.cs", "src\App\Program.cs", "src\App\MainWindow.cs"
)
$appArgs += @("/r:System.Runtime.WindowsRuntime.dll", "/r:System.Runtime.InteropServices.WindowsRuntime.dll",
    "/r:System.Numerics.dll", "/r:System.Numerics.Vectors.dll", "/r:System.Runtime.dll")
foreach ($namespace in @("UI", "Foundation", "Graphics", "System", "Data")) {
    $appArgs += "/r:$env:SystemRoot\System32\WinMetadata\Windows.$namespace.winmd"
}
$logoPng = Join-Path $RootDir "assets\careyclash_logo.png"
if (Test-Path $logoPng) { $appArgs = @("/resource:$logoPng,careyclash_logo.png") + $appArgs }
if (Test-Path $iconFile) { $appArgs = @("/win32icon:$iconFile") + $appArgs }
& $csc @appArgs
if ($LASTEXITCODE -ne 0) { Write-Host "[ERROR] Failed to compile CareyClash.exe" -ForegroundColor Red; exit 1 }


if (!$BuildOnly) {
    if (!(Test-Path "core\mihomo.exe")) { & "$PSScriptRoot\download_core.ps1" }
    Start-Process -FilePath (Join-Path $stageDir "CareyClash.exe") -WorkingDirectory $stageDir
}
exit 0
